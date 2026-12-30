#include <QCoreApplication>
#include "credential_store.h"

#include <QMutex>
#include <QMutexLocker>
#include <utility>
#include <atomic>

#ifdef Q_OS_WIN
#include <QCryptographicHash>
#include <string>
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <wincred.h>
#endif

#ifdef Q_OS_MACOS
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <QScopeGuard>
#endif

#ifdef Q_OS_LINUX
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusVariant>
#include <QMap>
#include <QVariant>

struct FfmpegppSecret {
    QDBusObjectPath session;
    QByteArray parameters;
    QByteArray value;
    QString contentType;
};
Q_DECLARE_METATYPE(FfmpegppSecret)

static QDBusArgument& operator<<(QDBusArgument& argument, const FfmpegppSecret& secret) {
    argument.beginStructure();
    argument << secret.session << secret.parameters << secret.value << secret.contentType;
    argument.endStructure();
    return argument;
}
static const QDBusArgument& operator>>(const QDBusArgument& argument, FfmpegppSecret& secret) {
    argument.beginStructure();
    argument >> secret.session >> secret.parameters >> secret.value >> secret.contentType;
    argument.endStructure();
    return argument;
}
#endif

namespace ffmpegpp::app {
namespace {
QMutex backendMutex;
std::shared_ptr<CredentialBackend> injectedBackend;
std::atomic<quint64> backendGeneration{0};

bool fail(QString* error, const QString& message) {
    if (error) *error = message;
    return false;
}

class SystemCredentialBackend final : public CredentialBackend {
#ifdef Q_OS_MACOS
    static CFMutableDictionaryRef keychainQuery(const QString& service, const QString& account) {
        auto query = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const auto serviceBytes = service.toUtf8(), accountBytes = account.toUtf8();
        auto serviceName = CFStringCreateWithBytes(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(serviceBytes.constData()), serviceBytes.size(), kCFStringEncodingUTF8, false);
        auto accountName = CFStringCreateWithBytes(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(accountBytes.constData()), accountBytes.size(), kCFStringEncodingUTF8, false);
        CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
        CFDictionarySetValue(query, kSecAttrService, serviceName);
        CFDictionarySetValue(query, kSecAttrAccount, accountName);
        CFRelease(serviceName); CFRelease(accountName);
        return query;
    }
    static bool keychainFailure(QString* error, OSStatus status) {
        return fail(error, QCoreApplication::translate("FppUi", "系统钥匙串操作失败（错误码 %1），请检查钥匙串是否解锁以及访问权限。").arg(status));
    }
#endif
#ifdef Q_OS_LINUX
    using Attributes = QMap<QString, QString>;
    static constexpr auto serviceName = "org.freedesktop.secrets";

    static QDBusMessage call(const QString& path, const QString& interface,
                             const QString& method, const QVariantList& arguments = {}) {
        auto message = QDBusMessage::createMethodCall(QLatin1String(serviceName), path, interface, method);
        message.setArguments(arguments);
        return QDBusConnection::sessionBus().call(message, QDBus::Block, 2500);
    }

    static Attributes attributes(const QString& service, const QString& account) {
        return {{QStringLiteral("application"), QStringLiteral("ffmpegpp")},
                {QStringLiteral("service"), service}, {QStringLiteral("account"), account}};
    }

    static bool search(const QString& service, const QString& account, QList<QDBusObjectPath>* items, QString* error) {
        qDBusRegisterMetaType<Attributes>();
        const auto reply = call(QStringLiteral("/org/freedesktop/secrets"),
            QStringLiteral("org.freedesktop.Secret.Service"), QStringLiteral("SearchItems"),
            {QVariant::fromValue(attributes(service, account))});
        if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().size() != 2)
            return fail(error, QCoreApplication::translate("FppUi", "系统凭据库不可用；请启用 Secret Service 后重试。"));
        const auto locked = qdbus_cast<QList<QDBusObjectPath>>(reply.arguments().at(1));
        if (!locked.isEmpty()) return fail(error, QCoreApplication::translate("FppUi", "系统凭据库已锁定；请在系统中解锁后重试。"));
        *items = qdbus_cast<QList<QDBusObjectPath>>(reply.arguments().at(0));
        return true;
    }

    class Session final {
    public:
        Session() {
            qDBusRegisterMetaType<FfmpegppSecret>();
            const auto reply = call(QStringLiteral("/org/freedesktop/secrets"),
                QStringLiteral("org.freedesktop.Secret.Service"), QStringLiteral("OpenSession"),
                {QStringLiteral("plain"), QVariant::fromValue(QDBusVariant(QString{}))});
            if (reply.type() != QDBusMessage::ErrorMessage && reply.arguments().size() == 2)
                path = qdbus_cast<QDBusObjectPath>(reply.arguments().at(1));
        }
        ~Session() {
            if (valid()) (void)call(path.path(), QStringLiteral("org.freedesktop.Secret.Session"), QStringLiteral("Close"));
        }
        Session(const Session&) = delete;
        Session& operator=(const Session&) = delete;
        bool valid() const { return !path.path().isEmpty() && path.path() != QStringLiteral("/"); }
        QDBusObjectPath path;
    };
#elif defined(Q_OS_WIN)
    static std::wstring targetName(const QString& service, const QString& account) {
        QByteArray identity = service.toUtf8();
        identity.append('\0');
        identity.append(account.toUtf8());
        const auto digest = QCryptographicHash::hash(identity, QCryptographicHash::Sha256).toHex();
        return L"FFmpegPlusPlus:" + QString::fromLatin1(digest).toStdWString();
    }

    static bool windowsFailure(QString* error, const QString& operation) {
        return fail(error, QStringLiteral("Windows Credential Manager %1 failed (error %2).")
                    .arg(operation).arg(GetLastError()));
    }
#endif
public:
    bool read(const QString& service, const QString& account, QString* value, QString* error) override {
#ifdef Q_OS_LINUX
        QList<QDBusObjectPath> items;
        if (!search(service, account, &items, error)) return false;
        if (items.isEmpty()) return true;
        if (items.size() != 1) return fail(error, QCoreApplication::translate("FppUi", "系统凭据库存在重复记录，请先在系统凭据管理器中处理。"));
        const Session session;
        if (!session.valid()) return fail(error, QCoreApplication::translate("FppUi", "无法打开系统凭据会话。"));
        const auto reply = call(items.first().path(), QStringLiteral("org.freedesktop.Secret.Item"),
                                QStringLiteral("GetSecret"), {QVariant::fromValue(session.path)});
        if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().size() != 1)
            return fail(error, QCoreApplication::translate("FppUi", "无法读取系统凭据。"));
        const auto secret = qdbus_cast<FfmpegppSecret>(reply.arguments().first());
        if (secret.value.size() > 1024 * 1024) return fail(error, QCoreApplication::translate("FppUi", "系统凭据记录过大。"));
        if (value) *value = QString::fromUtf8(secret.value);
        return true;
#elif defined(Q_OS_WIN)
        const auto target = targetName(service, account);
        PCREDENTIALW credential = nullptr;
        if (!CredReadW(target.c_str(), CRED_TYPE_GENERIC, 0, &credential)) {
            if (GetLastError() == ERROR_NOT_FOUND) return true;
            return windowsFailure(error, QStringLiteral("read"));
        }
        const QByteArray bytes(reinterpret_cast<const char*>(credential->CredentialBlob),
                               static_cast<qsizetype>(credential->CredentialBlobSize));
        if (value) *value = QString::fromUtf8(bytes);
        CredFree(credential);
        return true;
#elif defined(Q_OS_MACOS)
        auto query = keychainQuery(service, account);
        const auto releaseQuery = qScopeGuard([query] { CFRelease(query); });
        CFDictionarySetValue(query, kSecReturnData, kCFBooleanTrue);
        CFDictionarySetValue(query, kSecMatchLimit, kSecMatchLimitOne);
        CFTypeRef result = nullptr;
        const auto status = SecItemCopyMatching(query, &result);
        const auto releaseResult = qScopeGuard([&result] { if (result) CFRelease(result); });
        if (status == errSecItemNotFound) return true;
        if (status != errSecSuccess) return keychainFailure(error, status);
        if (!result || CFGetTypeID(result) != CFDataGetTypeID()) return fail(error, QCoreApplication::translate("FppUi", "系统钥匙串返回了无效记录。"));
        const auto data = static_cast<CFDataRef>(result);
        if (CFDataGetLength(data) > 1024 * 1024) return fail(error, QCoreApplication::translate("FppUi", "系统凭据记录过大。"));
        if (value) *value = QString::fromUtf8(reinterpret_cast<const char*>(CFDataGetBytePtr(data)), CFDataGetLength(data));
        return true;
#else
        Q_UNUSED(service) Q_UNUSED(account) Q_UNUSED(value)
        return fail(error, QCoreApplication::translate("FppUi", "此平台尚无可用系统凭据后端；未保存任何明文凭据。"));
#endif
    }

    bool write(const QString& service, const QString& account, const QString& value, QString* error) override {
#ifdef Q_OS_LINUX
        QList<QDBusObjectPath> items;
        if (!search(service, account, &items, error)) return false;
        const Session session;
        if (!session.valid()) return fail(error, QCoreApplication::translate("FppUi", "无法打开系统凭据会话。"));
        const auto alias = call(QStringLiteral("/org/freedesktop/secrets"),
            QStringLiteral("org.freedesktop.Secret.Service"), QStringLiteral("ReadAlias"), {QStringLiteral("default")});
        if (alias.type() == QDBusMessage::ErrorMessage || alias.arguments().size() != 1)
            return fail(error, QCoreApplication::translate("FppUi", "无法读取系统凭据默认集合。"));
        const auto collection = qdbus_cast<QDBusObjectPath>(alias.arguments().first());
        if (collection.path().isEmpty() || collection.path() == QStringLiteral("/"))
            return fail(error, QCoreApplication::translate("FppUi", "系统凭据库没有默认集合；请先在系统中创建。"));
        const auto locked = call(collection.path(), QStringLiteral("org.freedesktop.DBus.Properties"),
            QStringLiteral("Get"), {QStringLiteral("org.freedesktop.Secret.Collection"), QStringLiteral("Locked")});
        if (locked.type() == QDBusMessage::ErrorMessage || locked.arguments().size() != 1 ||
            qdbus_cast<QDBusVariant>(locked.arguments().first()).variant().toBool())
            return fail(error, QCoreApplication::translate("FppUi", "系统凭据库不可用或已锁定；请在系统中解锁后重试。"));
        const QVariantMap properties{
            {QStringLiteral("org.freedesktop.Secret.Item.Label"), QStringLiteral("FFmpeg++ ") + service},
            {QStringLiteral("org.freedesktop.Secret.Item.Attributes"), QVariant::fromValue(attributes(service, account))}};
        const FfmpegppSecret secret{session.path, {}, value.toUtf8(), QStringLiteral("text/plain; charset=utf-8")};
        const auto reply = call(collection.path(), QStringLiteral("org.freedesktop.Secret.Collection"),
            QStringLiteral("CreateItem"), {properties, QVariant::fromValue(secret), true});
        if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().size() != 2 ||
            qdbus_cast<QDBusObjectPath>(reply.arguments().at(1)).path() != QStringLiteral("/"))
            return fail(error, QCoreApplication::translate("FppUi", "系统凭据保存失败；请在系统凭据管理器中确认权限后重试。"));
        return true;
#elif defined(Q_OS_WIN)
        QByteArray secret = value.toUtf8();
        if (secret.size() > CRED_MAX_CREDENTIAL_BLOB_SIZE) {
            secret.fill('\0');
            return fail(error, QCoreApplication::translate("FppUi", "凭据超过 Windows Credential Manager 的大小限制。"));
        }
        const auto target = targetName(service, account);
        CREDENTIALW credential{};
        credential.Type = CRED_TYPE_GENERIC;
        credential.TargetName = const_cast<LPWSTR>(target.c_str());
        credential.CredentialBlobSize = static_cast<DWORD>(secret.size());
        credential.CredentialBlob = reinterpret_cast<LPBYTE>(secret.data());
        credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
        const bool saved = CredWriteW(&credential, 0) != FALSE;
        secret.fill('\0');
        return saved || windowsFailure(error, QStringLiteral("write"));
#elif defined(Q_OS_MACOS)
        auto query = keychainQuery(service, account);
        const auto releaseQuery = qScopeGuard([query] { CFRelease(query); });
        auto bytes = value.toUtf8();
        const auto wipe = qScopeGuard([&bytes] { bytes.fill('\0'); });
        auto data = CFDataCreate(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(bytes.constData()), bytes.size());
        const auto releaseData = qScopeGuard([data] { CFRelease(data); });
        const void* keys[] = {kSecValueData};
        const void* values[] = {data};
        auto changes = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const auto releaseChanges = qScopeGuard([changes] { CFRelease(changes); });
        auto status = SecItemUpdate(query, changes);
        if (status == errSecItemNotFound) {
            CFDictionarySetValue(query, kSecValueData, data);
            status = SecItemAdd(query, nullptr);
        }
        return status == errSecSuccess || keychainFailure(error, status);
#else
        Q_UNUSED(service) Q_UNUSED(account) Q_UNUSED(value)
        return fail(error, QCoreApplication::translate("FppUi", "此平台尚无可用系统凭据后端；未保存任何明文凭据。"));
#endif
    }

    bool remove(const QString& service, const QString& account, QString* error) override {
#ifdef Q_OS_LINUX
        QList<QDBusObjectPath> items;
        if (!search(service, account, &items, error)) return false;
        for (const auto& item : items) {
            const auto reply = call(item.path(), QStringLiteral("org.freedesktop.Secret.Item"), QStringLiteral("Delete"));
            if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().size() != 1 ||
                qdbus_cast<QDBusObjectPath>(reply.arguments().first()).path() != QStringLiteral("/"))
                return fail(error, QCoreApplication::translate("FppUi", "无法删除系统凭据；请在系统中检查权限。"));
        }
        return true;
#elif defined(Q_OS_WIN)
        const auto target = targetName(service, account);
        if (CredDeleteW(target.c_str(), CRED_TYPE_GENERIC, 0)) return true;
        if (GetLastError() == ERROR_NOT_FOUND) return true;
        return windowsFailure(error, QStringLiteral("delete"));
#elif defined(Q_OS_MACOS)
        auto query = keychainQuery(service, account);
        const auto releaseQuery = qScopeGuard([query] { CFRelease(query); });
        const auto status = SecItemDelete(query);
        return status == errSecSuccess || status == errSecItemNotFound || keychainFailure(error, status);
#else
        Q_UNUSED(service) Q_UNUSED(account)
        return fail(error, QCoreApplication::translate("FppUi", "此平台尚无可用系统凭据后端。"));
#endif
    }
};

std::shared_ptr<CredentialBackend> backend() {
    const QMutexLocker lock(&backendMutex);
    static const auto system = std::make_shared<SystemCredentialBackend>();
    return injectedBackend ? injectedBackend : system;
}

bool valid(const QString& service, const QString& account, QString* error) {
    if (error) error->clear();
    if (service.trimmed().isEmpty() || account.trimmed().isEmpty())
        return fail(error, QCoreApplication::translate("FppUi", "凭据服务和账户标识不能为空。"));
    return true;
}
} // namespace

bool readCredential(const QString& service, const QString& account, QString* value, QString* error) {
    if (value) value->clear();
    if (!valid(service, account, error)) return false;
    QString restored;
    QString backendError;
    const auto store = backend();
    if (!store->read(service, account, &restored, &backendError))
        return fail(error, dynamic_cast<SystemCredentialBackend*>(store.get()) && !backendError.isEmpty() ? backendError : QCoreApplication::translate("FppUi", "无法读取系统凭据；请检查凭据库是否可用并已解锁。"));
    if (value) *value = std::move(restored);
    return true;
}
bool writeCredential(const QString& service, const QString& account, const QString& value, QString* error) {
    if (!valid(service, account, error)) return false;
    QString backendError;
    const auto store = backend();
    if (!store->write(service, account, value, &backendError))
        return fail(error, dynamic_cast<SystemCredentialBackend*>(store.get()) && !backendError.isEmpty() ? backendError : QStringLiteral("系统凭据保存失败；请检查凭据库是否可用并已解锁。"));
    QString restored;
    const bool verified = store->read(service, account, &restored, &backendError) && restored == value;
    restored.fill(QChar::Null);
    return verified || fail(error, QCoreApplication::translate("FppUi", "系统凭据写入后回读校验失败，请检查凭据库权限。"));
}
bool removeCredential(const QString& service, const QString& account, QString* error) {
    if (!valid(service, account, error)) return false;
    QString backendError;
    return backend()->remove(service, account, &backendError) ||
        fail(error, QCoreApplication::translate("FppUi", "无法删除系统凭据；请检查凭据库是否可用并已解锁。"));
}
std::shared_ptr<CredentialBackend> setCredentialBackendForTesting(std::shared_ptr<CredentialBackend> replacement) {
    const QMutexLocker lock(&backendMutex);
    ++backendGeneration;
    return std::exchange(injectedBackend, std::move(replacement));
}
quint64 credentialBackendGeneration() { return backendGeneration.load(); }
} // namespace ffmpegpp::app
