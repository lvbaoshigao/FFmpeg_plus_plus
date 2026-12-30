#include <QCoreApplication>
#include "ai_provider_store.h"
#include "credential_store.h"

#include <QHash>
#include <QJsonDocument>
#include <QJsonParseError>
#include <QMutex>
#include <QMutexLocker>
#include <QRegularExpression>
#include <QSet>
#include <QSettings>
#include <QUrl>
#include <QUrlQuery>
#include <QUuid>

#include <algorithm>
#include <cmath>

namespace ffmpegpp::app {
namespace {
constexpr auto profilesKey = "ai/providersV1";
constexpr auto selectedKey = "ai/selectedProviderId";
const QString credentialService = QStringLiteral("ffmpegpp.ai");
QMutex storeMutex;
thread_local QString lastError;
struct CredentialState { QString value; bool restored = false; bool failed = false; QString account; bool missing = false; };
QHash<QString, CredentialState> credentialStates;
QHash<QString, quint64> rotations;
quint64 cachedBackendGeneration = credentialBackendGeneration();

void synchronizeBackend() {
    const auto generation = credentialBackendGeneration();
    if (cachedBackendGeneration == generation) return;
    credentialStates.clear();
    rotations.clear();
    cachedBackendGeneration = generation;
}
QString accountOf(const QJsonObject& profile) {
    const auto reference = profile.value(QStringLiteral("credential_ref")).toString();
    return reference.isEmpty() ? QStringLiteral("profile.") + profile.value(QStringLiteral("id")).toString() : reference;
}
QString newAccount(const QString& id) {
    return QStringLiteral("profile.") + id + QLatin1Char('.') + QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QString stateKey(const QString& id) {
    QSettings settings;
    return settings.fileName() + QLatin1Char('\n') + id;
}
bool fail(QString* error, const QString& message) {
    lastError = message;
    if (error) *error = message;
    return false;
}
bool controls(const QString& value) {
    return std::any_of(value.cbegin(), value.cend(), [](QChar ch) {
        return ch.unicode() < 0x20 || ch.unicode() == 0x7f;
    });
}
bool whitespace(const QString& value) {
    return std::any_of(value.cbegin(), value.cend(), [](QChar ch) { return ch.isSpace(); });
}
bool httpUrl(const QString& value, bool empty = false) {
    if (value.isEmpty()) return empty;
    const QUrl url(value, QUrl::StrictMode);
    const auto port = url.port(url.scheme() == QStringLiteral("https") ? 443 : 80);
    return url.isValid() && (url.scheme() == QStringLiteral("http") || url.scheme() == QStringLiteral("https")) &&
        !url.host().isEmpty() && url.userInfo().isEmpty() && !url.hasFragment() && !whitespace(value) &&
        !controls(value) && port > 0 && port <= 65535;
}
QJsonArray strings(const QJsonValue& value) {
    QJsonArray result;
    for (const auto& item : value.toArray()) if (item.isString() && !item.toString().trimmed().isEmpty()) result.append(item.toString().trimmed());
    return result;
}
QJsonArray headersOf(const QJsonObject& object) {
    if (object.value(QStringLiteral("headers")).isArray()) return object.value(QStringLiteral("headers")).toArray();
    QJsonArray result;
    const auto headers = object.value(QStringLiteral("custom_headers")).toObject();
    for (auto it = headers.begin(); it != headers.end(); ++it)
        result.append(QJsonObject{{QStringLiteral("name"), it.key()}, {QStringLiteral("value"), it.value().toString()}});
    return result;
}
void setHeaders(QJsonObject& profile, const QJsonArray& headers) {
    profile.insert(QStringLiteral("headers"), headers);
    QJsonObject custom;
    for (const auto& value : headers) { const auto h = value.toObject(); custom.insert(h.value(QStringLiteral("name")).toString(), h.value(QStringLiteral("value"))); }
    profile.insert(QStringLiteral("custom_headers"), custom);
}
QJsonObject normalize(QJsonObject object) {
    QJsonArray ids;
    QJsonArray models;
    QSet<QString> seen;
    QHash<QString,QJsonObject> configurations;
    for (const auto& value : object.value(QStringLiteral("model_settings")).toArray()) {
        const auto model = value.toObject();
        const auto id = model.value(QStringLiteral("id")).toString().trimmed();
        if (!id.isEmpty()) configurations.insert(id, model);
    }
    const auto add = [&](QString id, QJsonObject model) {
        id = id.trimmed();
        if (id.isEmpty() || seen.contains(id)) return;
        seen.insert(id);
        ids.append(id);
        if (configurations.contains(id)) model = configurations.value(id);
        model.insert(QStringLiteral("id"), id);
        if (!model.contains(QStringLiteral("display_name"))) model.insert(QStringLiteral("display_name"), QString{});
        if (!model.contains(QStringLiteral("enabled"))) model.insert(QStringLiteral("enabled"), true);
        if (!model.contains(QStringLiteral("capabilities"))) model.insert(QStringLiteral("capabilities"), QJsonArray{QStringLiteral("chat")});
        if (!model.contains(QStringLiteral("input_modalities"))) model.insert(QStringLiteral("input_modalities"), QJsonArray{QStringLiteral("text")});
        if (!model.contains(QStringLiteral("output_modalities"))) model.insert(QStringLiteral("output_modalities"), QJsonArray{QStringLiteral("text")});
        for (const auto* field : {"context_window", "max_tokens", "temperature", "top_p"})
            if (!model.contains(QLatin1String(field))) model.insert(QLatin1String(field), QJsonValue::Null);
        models.append(model);
    };
    for (const auto& value : object.value(QStringLiteral("models")).toArray())
        add(value.isString() ? value.toString() : value.toObject().value(QStringLiteral("id")).toString(), value.toObject());
    for (const auto& value : object.value(QStringLiteral("model_settings")).toArray())
        add(value.toObject().value(QStringLiteral("id")).toString(), value.toObject());
    add(object.value(QStringLiteral("model")).toString(), {});
    object.insert(QStringLiteral("models"), ids);
    object.insert(QStringLiteral("model_settings"), models);
    for (const auto& pair : {std::pair{"provider", "openai"}, {"group", ""}, {"api_path", ""}, {"proxy_url", ""}})
        if (!object.contains(QLatin1String(pair.first))) object.insert(QLatin1String(pair.first), QLatin1String(pair.second));
    if (!object.contains(QStringLiteral("enabled"))) object.insert(QStringLiteral("enabled"), true);
    if (!object.contains(QStringLiteral("multi_key_enabled"))) object.insert(QStringLiteral("multi_key_enabled"), false);
    if (!object.contains(QStringLiteral("context_window"))) object.insert(QStringLiteral("context_window"), 128000);
    if (!object.contains(QStringLiteral("max_tokens"))) object.insert(QStringLiteral("max_tokens"), 4096);
    if (!object.contains(QStringLiteral("temperature"))) object.insert(QStringLiteral("temperature"), 0.3);
    if (!object.contains(QStringLiteral("timeout_seconds"))) object.insert(QStringLiteral("timeout_seconds"), 10);
    setHeaders(object, headersOf(object));
    return object;
}
QJsonObject secretsOf(const QJsonObject& profile) {
    return {{QStringLiteral("api_key"), profile.value(QStringLiteral("api_key")).toString()},
            {QStringLiteral("api_keys"), strings(profile.value(QStringLiteral("api_keys")))},
            {QStringLiteral("headers"), headersOf(profile)}};
}
bool hasSecrets(const QJsonObject& secret) {
    if (!secret.value(QStringLiteral("api_key")).toString().isEmpty() || !secret.value(QStringLiteral("api_keys")).toArray().isEmpty()) return true;
    for (const auto& value : secret.value(QStringLiteral("headers")).toArray())
        if (!value.toObject().value(QStringLiteral("value")).toString().isEmpty()) return true;
    return false;
}
QString encodeSecret(const QJsonObject& object) {
    return hasSecrets(object) ? QString::fromUtf8(QJsonDocument(object).toJson(QJsonDocument::Compact)) : QString{};
}
bool decodeSecret(const QString& value, QJsonObject* result) {
    if (value.isEmpty()) { *result = {}; return true; }
    QJsonParseError error;
    const auto document = QJsonDocument::fromJson(value.toUtf8(), &error);
    if (error.error != QJsonParseError::NoError || !document.isObject()) return false;
    const auto object = document.object();
    if ((!object.value(QStringLiteral("api_key")).isUndefined() && !object.value(QStringLiteral("api_key")).isString()) ||
        (!object.value(QStringLiteral("api_keys")).isUndefined() && !object.value(QStringLiteral("api_keys")).isArray()) ||
        (!object.value(QStringLiteral("headers")).isUndefined() && !object.value(QStringLiteral("headers")).isArray())) return false;
    for (const auto& key : object.value(QStringLiteral("api_keys")).toArray()) if (!key.isString()) return false;
    for (const auto& header : object.value(QStringLiteral("headers")).toArray()) {
        const auto h = header.toObject();
        if (!header.isObject() || !h.value(QStringLiteral("name")).isString() || !h.value(QStringLiteral("value")).isString()) return false;
    }
    *result = object;
    return true;
}
QJsonObject scrub(QJsonObject profile, bool present) {
    profile.remove(QStringLiteral("api_key"));
    profile.remove(QStringLiteral("api_keys"));
    profile.remove(QStringLiteral("_credential_error"));
    QJsonArray headers;
    for (const auto& value : headersOf(profile)) headers.append(QJsonObject{{QStringLiteral("name"), value.toObject().value(QStringLiteral("name"))}});
    profile.insert(QStringLiteral("headers"), headers);
    profile.remove(QStringLiteral("custom_headers"));
    profile.insert(QStringLiteral("credentials_present"), present);
    return profile;
}
bool validateCredentialQueries(const QJsonObject& profile, QString* error) {
    for (const auto* field : {"api_url", "api_path", "proxy_url"}) {
        if (hasAiCredentialQuery(profile.value(QLatin1String(field)).toString()))
            return fail(error, QCoreApplication::translate("FppUi", "地址或请求路径不能包含凭据查询参数；请使用 API Key 或自定义请求头。"));
    }
    return true;
}
bool validate(const QJsonObject& profile, QString* error) {
    if (!validateCredentialQueries(profile, error)) return false;
    if (profile.value(QStringLiteral("id")).toString().trimmed().isEmpty() || profile.value(QStringLiteral("name")).toString().trimmed().isEmpty())
        return fail(error, QCoreApplication::translate("FppUi", "提供商 ID 和名称不能为空。"));
    const auto protocol = profile.value(QStringLiteral("provider")).toString();
    if (protocol != QStringLiteral("openai") && protocol != QStringLiteral("anthropic")) return fail(error, QCoreApplication::translate("FppUi", "提供商协议无效。"));
    if (!httpUrl(profile.value(QStringLiteral("api_url")).toString()) || !httpUrl(profile.value(QStringLiteral("proxy_url")).toString(), true))
        return fail(error, QCoreApplication::translate("FppUi", "API 或代理地址无效。"));
    const auto path = profile.value(QStringLiteral("api_path")).toString();
    const QUrl parsed(path, QUrl::StrictMode);
    if (!path.isEmpty() && (!parsed.isValid() || !parsed.isRelative() || !parsed.authority().isEmpty() ||
        path.startsWith(QStringLiteral("//")) || whitespace(path) || controls(path) || parsed.hasFragment() ||
        QUrl(profile.value(QStringLiteral("api_url")).toString()).hasQuery())) return fail(error, QCoreApplication::translate("FppUi", "请求路径无效。"));
    const auto bounded = [](QJsonValue value, double low, double high, bool integer) {
        const auto n = value.toDouble(-1);
        return value.isDouble() && std::isfinite(n) && n >= low && n <= high && (!integer || std::floor(n) == n);
    };
    if (!bounded(profile.value(QStringLiteral("context_window")), 1, 2147483647, true) ||
        !bounded(profile.value(QStringLiteral("max_tokens")), 1, 2147483647, true) ||
        profile.value(QStringLiteral("max_tokens")).toDouble() >= profile.value(QStringLiteral("context_window")).toDouble() ||
        !bounded(profile.value(QStringLiteral("temperature")), 0, 2, false) ||
        !bounded(profile.value(QStringLiteral("timeout_seconds")), 1, 300, true)) return fail(error, QCoreApplication::translate("FppUi", "生成预算、温度或超时无效。"));
    for (const auto& key : strings(profile.value(QStringLiteral("api_keys"))))
        if (controls(key.toString())) return fail(error, QStringLiteral("API Key 不能包含控制字符。"));
    if (controls(profile.value(QStringLiteral("api_key")).toString())) return fail(error, QStringLiteral("API Key 不能包含控制字符。"));
    QSet<QString> headerNames;
    const QRegularExpression headerPattern(QStringLiteral("^[!#$%&'*+.^_`|~0-9a-zA-Z-]+$"));
    for (const auto& value : headersOf(profile)) {
        const auto h = value.toObject();
        const auto name = h.value(QStringLiteral("name")).toString();
        if (!headerPattern.match(name).hasMatch() || controls(h.value(QStringLiteral("value")).toString()) || headerNames.contains(name.toLower()))
            return fail(error, QCoreApplication::translate("FppUi", "请求头名称、值无效或重复。"));
        headerNames.insert(name.toLower());
    }
    const QStringList capabilities{QStringLiteral("chat"), QStringLiteral("vision"), QStringLiteral("tools"), QStringLiteral("embedding"), QStringLiteral("reasoning")};
    const QStringList modalities{QStringLiteral("text"), QStringLiteral("image"), QStringLiteral("voice")};
    for (const auto& value : profile.value(QStringLiteral("model_settings")).toArray()) {
        const auto model = value.toObject();
        const auto id = model.value(QStringLiteral("id")).toString();
        if (id.isEmpty() || whitespace(id) || controls(id)) return fail(error, QCoreApplication::translate("FppUi", "模型 ID 无效。"));
        for (const auto& cap : model.value(QStringLiteral("capabilities")).toArray()) if (!cap.isString() || !capabilities.contains(cap.toString())) return fail(error, QCoreApplication::translate("FppUi", "模型能力无效。"));
        for (const auto* field : {"input_modalities", "output_modalities"}) {
            const auto values = model.value(QLatin1String(field)).toArray();
            if (values.isEmpty()) return fail(error, QCoreApplication::translate("FppUi", "模型输入和输出至少选择一种模态。"));
            for (const auto& modality : values) if (!modality.isString() || !modalities.contains(modality.toString())) return fail(error, QCoreApplication::translate("FppUi", "模型模态无效。"));
        }
        const auto inherited = [&](const char* field) { const auto n = model.value(QLatin1String(field)); return n.isNull() || n.isUndefined() ? profile.value(QLatin1String(field)) : n; };
        if (!bounded(inherited("context_window"), 1, 2147483647, true) || !bounded(inherited("max_tokens"), 1, 2147483647, true) ||
            inherited("max_tokens").toDouble() >= inherited("context_window").toDouble() || !bounded(inherited("temperature"), 0, 2, false) ||
            (!model.value(QStringLiteral("top_p")).isNull() && !model.value(QStringLiteral("top_p")).isUndefined() && !bounded(model.value(QStringLiteral("top_p")), 0, 1, false)))
            return fail(error, QCoreApplication::translate("FppUi", "模型覆盖参数无效；最大输出须小于上下文。"));
    }
    return true;
}
QJsonArray loadUnlocked(bool refreshCredentials = false) {
    QSettings settings;
    settings.setFallbacksEnabled(false);
    const auto bytes = settings.value(QLatin1String(profilesKey)).toByteArray();
    QJsonParseError error;
    const auto document = QJsonDocument::fromJson(bytes, &error);
    if (!bytes.isEmpty() && (error.error != QJsonParseError::NoError || !document.isArray())) {
        lastError = QCoreApplication::translate("FppUi", "部分本机 AI 设置无法读取；请检查现有条目。");
        return {};
    }
    QJsonArray output;
    QJsonArray persisted;
    bool migrated = false;
    QSet<QString> ids;
    for (const auto& value : document.array()) {
        if (!value.isObject()) { lastError = QCoreApplication::translate("FppUi", "AI 设置含无效条目。"); persisted.append(value); continue; }
        const auto raw = value.toObject();
        auto profile = normalize(raw);
        const auto id = profile.value(QStringLiteral("id")).toString();
        if (id.isEmpty() || ids.contains(id)) { lastError = QCoreApplication::translate("FppUi", "AI 设置含缺失或重复 ID。"); persisted.append(value); continue; }
        ids.insert(id);
        const auto legacy = secretsOf(raw);
        const bool legacyPresent = hasSecrets(legacy);
        const bool expected = raw.value(QStringLiteral("credentials_present")).toBool() || legacyPresent;
        QString secretValue;
        QString credentialError;
        const auto account = accountOf(raw);
        auto& state = credentialStates[stateKey(id)];
        const bool cached = expected && !refreshCredentials && state.account == account && (state.restored || state.failed);
        // Only an explicit refresh retries failed credential reads. Runtime routing
        // reuses the restored value, so a chat turn never rereads every keyring item.
        const bool restored = cached ? state.restored && !state.failed :
            (!expected || readCredential(credentialService, account, &secretValue, &credentialError));
        if (cached) secretValue = state.value;
        else state = {secretValue, restored, !restored && expected, account};
        QJsonObject secret;
        bool usable = restored && decodeSecret(secretValue, &secret);
        if (restored && !usable) credentialError = QCoreApplication::translate("FppUi", "系统 AI 凭据记录格式无效；未覆盖该记录。");
        if (usable && legacyPresent) {
            // A migration cannot replace an unrelated secure record.
            const auto legacyValue = encodeSecret(legacy);
            if ((!secretValue.isEmpty() && secretValue != legacyValue) ||
                (secretValue.isEmpty() && !writeCredential(credentialService, account, legacyValue, &credentialError))) usable = false;
            else {
                secret = legacy; secretValue = legacyValue; state = {secretValue, true, false, account};
                migrated = true;
            }
        }
        if (usable && expected && secretValue.isEmpty()) {
            usable = false;
            credentialError = QCoreApplication::translate("FppUi", "该提供商的系统凭据缺失，请重新输入并保存。");
            state.missing = true;
        }
        if (!usable && expected) {
            if (credentialError.isEmpty()) credentialError = QCoreApplication::translate("FppUi", "系统 AI 凭据无法恢复；请检查系统凭据库。");
            profile.insert(QStringLiteral("_credential_error"), credentialError);
            lastError = credentialError;
            state.failed = true;
        }
        profile.insert(QStringLiteral("api_key"), usable ? secret.value(QStringLiteral("api_key")).toString() : QString{});
        profile.insert(QStringLiteral("api_keys"), usable ? secret.value(QStringLiteral("api_keys")).toArray() : QJsonArray{});
        if (usable && secret.contains(QStringLiteral("headers"))) setHeaders(profile, secret.value(QStringLiteral("headers")).toArray());
        else if (!usable && expected) setHeaders(profile, {});
        profile.insert(QStringLiteral("credentials_present"), expected || !secretValue.isEmpty());
        output.append(profile);
        persisted.append(usable && legacyPresent ? scrub(raw, true) : raw);
    }
    if (migrated) {
        settings.setValue(QLatin1String(profilesKey), QJsonDocument(persisted).toJson(QJsonDocument::Compact));
        settings.sync();
        if (settings.status() != QSettings::NoError) lastError = QCoreApplication::translate("FppUi", "系统凭据已保存，但旧设置清理失败；请检查配置目录权限。");
    }
    return output;
}
QJsonArray effectiveKeys(const QJsonObject& profile) {
    if (profile.value(QStringLiteral("multi_key_enabled")).toBool()) {
        const auto keys = strings(profile.value(QStringLiteral("api_keys")));
        if (!keys.isEmpty()) return keys;
    }
    const auto key = profile.value(QStringLiteral("api_key")).toString().trimmed();
    return key.isEmpty() ? QJsonArray{} : QJsonArray{key};
}
} // namespace

bool hasAiCredentialQuery(const QString& address) {
    const QUrlQuery query{QUrl(address, QUrl::StrictMode)};
    static const QSet<QString> credentialNames{
        QStringLiteral("key"), QStringLiteral("apikey"), QStringLiteral("xapikey"), QStringLiteral("subscriptionkey"),
        QStringLiteral("token"), QStringLiteral("apitoken"), QStringLiteral("accesstoken"), QStringLiteral("refreshtoken"),
        QStringLiteral("authtoken"), QStringLiteral("bearertoken"), QStringLiteral("idtoken"),
        QStringLiteral("auth"), QStringLiteral("authorization"), QStringLiteral("bearer"),
        QStringLiteral("secret"), QStringLiteral("apisecret"), QStringLiteral("clientsecret"), QStringLiteral("secretkey"),
        QStringLiteral("password"), QStringLiteral("passwd"), QStringLiteral("credential"), QStringLiteral("credentials"),
        QStringLiteral("signature")};
    for (const auto& item : query.queryItems(QUrl::FullyDecoded)) {
        auto name = item.first;
        // Gateways may decode a query name more than once. Inspect each stable
        // name without changing the URL or decoding values into diagnostics.
        while (name.contains(QLatin1Char('%'))) {
            const auto decoded = QUrl::fromPercentEncoding(name.toUtf8());
            if (decoded == name) break;
            name = decoded;
        }
        name = name.toLower();
        name.remove(QLatin1Char('_'));
        name.remove(QLatin1Char('-'));
        if (credentialNames.contains(name)) return true;
    }
    return false;
}

QJsonArray loadAiProviders() { const QMutexLocker lock(&storeMutex); synchronizeBackend(); lastError.clear(); return loadUnlocked(true); }
QString aiProviderStoreError() { return lastError; }

bool storeAiProviders(const QJsonArray& providers, const QString& selectedId, QString* error) {
    const QMutexLocker lock(&storeMutex);
    synchronizeBackend();
    lastError.clear();
    if (error) error->clear();
    QJsonArray normalized;
    QSet<QString> ids;
    for (const auto& value : providers) {
        if (!value.isObject()) return fail(error, QCoreApplication::translate("FppUi", "提供商配置必须为对象。"));
        auto profile = normalize(value.toObject());
        const auto id = profile.value(QStringLiteral("id")).toString();
        if (ids.contains(id)) return fail(error, QCoreApplication::translate("FppUi", "提供商 ID 重复。"));
        if (!validate(profile, error)) return false;
        ids.insert(id);
        normalized.append(profile);
    }
    if (!selectedId.isEmpty() && !ids.contains(selectedId)) return fail(error, QCoreApplication::translate("FppUi", "选中的提供商不存在。"));
    QSettings settings;
    settings.setFallbacksEnabled(false);
    const bool hadProviders = settings.contains(QLatin1String(profilesKey));
    const bool hadSelected = settings.contains(QLatin1String(selectedKey));
    const auto previousBytes = settings.value(QLatin1String(profilesKey));
    const auto previousSelected = settings.value(QLatin1String(selectedKey));
    QJsonParseError previousParseError;
    const auto previousDocument = QJsonDocument::fromJson(previousBytes.toByteArray(), &previousParseError);
    if (!previousBytes.toByteArray().isEmpty() && (previousParseError.error != QJsonParseError::NoError || !previousDocument.isArray()))
        return fail(error, QCoreApplication::translate("FppUi", "现有 AI 设置损坏；请先修复配置文件，未覆盖任何条目。"));
    const auto old = previousDocument.array();
    QHash<QString, QJsonObject> oldProfiles;
    for (const auto& value : old) {
        const auto profile = value.toObject();
        const auto id = profile.value(QStringLiteral("id")).toString();
        if (!value.isObject() || id.isEmpty() || oldProfiles.contains(id))
            return fail(error, QCoreApplication::translate("FppUi", "现有 AI 设置含无效或重复条目；未覆盖任何条目。"));
        oldProfiles.insert(id, profile);
    }
    struct Record { QString account; QString value; };
    QList<Record> staged;
    QList<Record> obsolete;
    QHash<QString, CredentialState> committedStates;
    QSet<QString> changedIds;
    QJsonArray persisted;
    const auto restore = [&](const QJsonObject& oldProfile, const QString& id, bool required, bool allowMissing, CredentialState* state) {
        const auto account = oldProfile.isEmpty() ? QStringLiteral("profile.") + id : accountOf(oldProfile);
        const bool expected = oldProfile.value(QStringLiteral("credentials_present")).toBool() || hasSecrets(secretsOf(oldProfile));
        *state = credentialStates.value(stateKey(id));
        if (state->account != account || (!state->restored && !state->failed)) {
            QString current;
            QString readError;
            if (!readCredential(credentialService, account, &current, &readError)) {
                if (required) return fail(error, readError);
                *state = {{}, true, false, account};
                return true;
            }
            *state = {current, true, false, account};
            state->missing = expected && current.isEmpty();
            if (oldProfile.isEmpty() && !current.isEmpty())
                return fail(error, QCoreApplication::translate("FppUi", "该 ID 已有未恢复的系统凭据；请使用新提供商 ID。"));
        }
        if (oldProfile.isEmpty() && !state->value.isEmpty())
            return fail(error, QCoreApplication::translate("FppUi", "该 ID 已有未恢复的系统凭据；请使用新提供商 ID。"));
        if (state->failed && !(allowMissing && state->missing))
            return fail(error, QCoreApplication::translate("FppUi", "该提供商凭据未能恢复；请修复系统凭据库后重新打开设置。"));
        QJsonObject decoded;
        if (!decodeSecret(state->value, &decoded)) return fail(error, QCoreApplication::translate("FppUi", "系统 AI 凭据记录格式无效；未覆盖该记录。"));
        return true;
    };
    for (const auto& value : normalized) {
        const auto profile = value.toObject();
        const auto id = profile.value(QStringLiteral("id")).toString();
        const auto oldProfile = oldProfiles.value(id);
        const auto next = encodeSecret(secretsOf(profile));
        const bool expected = oldProfile.value(QStringLiteral("credentials_present")).toBool() || hasSecrets(secretsOf(oldProfile));
        CredentialState state;
        if (oldProfile.isEmpty() || expected || !next.isEmpty()) {
            if (!restore(oldProfile, id, expected || !next.isEmpty(), true, &state)) return false;
        } else state = {{}, true, false, accountOf(oldProfile)};
        const bool knownMissing = expected && !oldProfile.isEmpty() && state.missing && state.account == accountOf(oldProfile);
        const bool matchingResolvedCredential = expected && !oldProfile.isEmpty() && state.restored && !state.failed &&
            state.account == accountOf(oldProfile) && state.value == next;
        if (profile.contains(QStringLiteral("_credential_error")) && !knownMissing && !matchingResolvedCredential)
            return fail(error, QCoreApplication::translate("FppUi", "该提供商凭据未能恢复；请修复系统凭据库后重新打开设置。"));
        if (expected && state.value.isEmpty() && !hasSecrets(secretsOf(oldProfile)) && !state.missing)
            return fail(error, QCoreApplication::translate("FppUi", "该提供商的系统凭据缺失；请修复后重新打开设置。"));
        const bool retainedMissing = knownMissing && next.isEmpty();
        auto stored = scrub(profile, !next.isEmpty() || retainedMissing);
        // References are controlled by this store, never by an incoming draft.
        stored.remove(QStringLiteral("credential_ref"));
        QString nextAccount = state.account;
        if (state.value != next) {
            changedIds.insert(id);
            if (!state.value.isEmpty()) obsolete.append({state.account, state.value});
            if (!next.isEmpty()) {
                nextAccount = newAccount(id);
                staged.append({nextAccount, next});
            }
        }
        if (retainedMissing || (!next.isEmpty() && nextAccount != QStringLiteral("profile.") + id))
            stored.insert(QStringLiteral("credential_ref"), nextAccount);
        persisted.append(stored);
        if (retainedMissing) committedStates.insert(stateKey(id), state);
        else committedStates.insert(stateKey(id), {next, true, false, next.isEmpty() ? accountOf(stored) : nextAccount});
    }
    for (auto it = oldProfiles.cbegin(); it != oldProfiles.cend(); ++it) {
        if (ids.contains(it.key())) continue;
        const bool expected = it->value(QStringLiteral("credentials_present")).toBool() || hasSecrets(secretsOf(*it));
        if (!expected) continue;
        CredentialState state;
        if (!restore(*it, it.key(), true, true, &state)) return false;
        if (!state.value.isEmpty()) obsolete.append({state.account, state.value});
    }
    QList<QString> attempted;
    const auto discardStaged = [&] {
        for (const auto& account : attempted) {
            QString ignored;
            (void)removeCredential(credentialService, account, &ignored);
        }
    };
    // Immutable version records leave every committed credential untouched until
    // QSettings atomically commits the complete array of new references.
    for (const auto& record : staged) {
        attempted.append(record.account);
        QString credentialError;
        if (!writeCredential(credentialService, record.account, record.value, &credentialError)) {
            discardStaged();
            return fail(error, credentialError);
        }
    }
    settings.setValue(QLatin1String(profilesKey), QJsonDocument(persisted).toJson(QJsonDocument::Compact));
    settings.setValue(QLatin1String(selectedKey), selectedId);
    settings.sync();
    if (settings.status() != QSettings::NoError) {
        if (hadProviders) settings.setValue(QLatin1String(profilesKey), previousBytes);
        else settings.remove(QLatin1String(profilesKey));
        if (hadSelected) settings.setValue(QLatin1String(selectedKey), previousSelected);
        else settings.remove(QLatin1String(selectedKey));
        settings.sync();
        discardStaged();
        return fail(error, QCoreApplication::translate("FppUi", "无法写入本机设置；旧系统凭据保留，设置已尝试还原。"));
    }
    for (auto it = oldProfiles.cbegin(); it != oldProfiles.cend(); ++it) {
        if (!ids.contains(it.key())) { credentialStates.remove(stateKey(it.key())); rotations.remove(stateKey(it.key())); }
    }
    for (auto it = committedStates.cbegin(); it != committedStates.cend(); ++it) credentialStates.insert(it.key(), it.value());
    for (const auto& id : changedIds) rotations.remove(stateKey(id));
    bool cleanupFailed = false;
    for (const auto& record : obsolete) {
        QString ignored;
        if (!removeCredential(credentialService, record.account, &ignored)) cleanupFailed = true;
    }
    if (cleanupFailed) lastError = QCoreApplication::translate("FppUi", "配置已保存；旧系统凭据清理未完成，请在系统凭据管理器中删除不再使用的 FFmpeg++ 记录。");
    return true;
}

QJsonObject activeAiProvider() {
    const QMutexLocker lock(&storeMutex);
    synchronizeBackend();
    lastError.clear();
    QSettings settings;
    settings.setFallbacksEnabled(false);
    const auto selected = settings.value(QLatin1String(selectedKey)).toString();
    const auto providers = loadUnlocked();
    if (selected.isEmpty()) return {};
    for (const auto& value : providers) {
        auto profile = value.toObject();
        if (profile.value(QStringLiteral("id")).toString() != selected) continue;
        if (!profile.value(QStringLiteral("enabled")).toBool(true)) { lastError = QCoreApplication::translate("FppUi", "当前提供商已停用。"); return {}; }
        if (profile.contains(QStringLiteral("_credential_error"))) { lastError = profile.value(QStringLiteral("_credential_error")).toString(); return {}; }
        lastError.clear();
        if (!validate(profile, nullptr)) return {};
        QString current;
        const auto requested = profile.value(QStringLiteral("model")).toString();
        for (const auto& m : profile.value(QStringLiteral("model_settings")).toArray()) {
            const auto model = m.toObject();
            if (!model.value(QStringLiteral("enabled")).toBool(true)) continue;
            if (current.isEmpty()) current = model.value(QStringLiteral("id")).toString();
            if (model.value(QStringLiteral("id")).toString() == requested) { current = requested; break; }
        }
        if (current.isEmpty()) { lastError = QCoreApplication::translate("FppUi", "当前提供商没有已启用模型。"); return {}; }
        profile.insert(QStringLiteral("model"), current);
        profile.remove(QStringLiteral("_credential_error"));
        return profile;
    }
    lastError = QCoreApplication::translate("FppUi", "当前提供商不存在；请重新选择。");
    return {};
}
QString aiCredential(const QString& profileId) {
    const QMutexLocker lock(&storeMutex);
    synchronizeBackend();
    lastError.clear();
    for (const auto& value : loadUnlocked()) {
        const auto profile = value.toObject();
        if (profile.value(QStringLiteral("id")).toString() != profileId) continue;
        lastError.clear();
        if (!profile.value(QStringLiteral("enabled")).toBool(true) || profile.contains(QStringLiteral("_credential_error"))) {
            lastError = QCoreApplication::translate("FppUi", "提供商已停用或凭据不可用。"); return {};
        }
        if (!validateCredentialQueries(profile, nullptr)) return {};
        const auto keys = effectiveKeys(profile);
        if (keys.isEmpty()) return {};
        auto& rotation = rotations[stateKey(profileId)];
        const auto key = keys.at(static_cast<qsizetype>(rotation % static_cast<quint64>(keys.size()))).toString();
        ++rotation;
        return key;
    }
    lastError = QCoreApplication::translate("FppUi", "提供商不存在。");
    return {};
}
} // namespace ffmpegpp::app
