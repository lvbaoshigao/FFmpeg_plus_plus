#include "fppx3.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <set>
#include <stdexcept>
#include <utility>
#include <vector>

#include "fppx2_format.h"
#include "fppx3_cbor.h"
#include "fppx_atomic_file.h"
#include "fppx_crypto.h"
#include "fppx_import_budget.h"
#include "fppx_validate.h"

namespace ffmpegpp {
namespace fd = fppx_detail;
namespace {

[[noreturn]] void invalid(const std::string& message) { throw std::runtime_error(message); }

Fppx2Result v3Result() {
    Fppx2Result result;
    result.formatVersion = FPPX3_VERSION;
    result.isNewFormat = true;
    return result;
}

uint16_t u16(const uint8_t* p) { return (uint16_t(p[0]) << 8) | p[1]; }
uint32_t u32(const uint8_t* p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | p[3];
}
void put16(std::vector<uint8_t>& out, uint16_t value) {
    out.push_back(uint8_t(value >> 8)); out.push_back(uint8_t(value));
}
void put32(std::vector<uint8_t>& out, uint32_t value) {
    for (int shift = 24; shift >= 0; shift -= 8) out.push_back(uint8_t(value >> shift));
}

const char* modeCapability(int mode) { return mode == 1 ? "graph-document-v1" : "quick-items-v1"; }
json defaultManifest(int mode) {
    return {{"document_schema_version", 1},
            {"required_capabilities", json::array({"typed-values-v1", modeCapability(mode)})},
            {"optional_capabilities", json::array()}};
}

void validateManifest(const json& manifest, Fppx2Result& result) {
    if (!manifest.is_object() || !manifest.contains("document_schema_version") ||
        !manifest["document_schema_version"].is_number_integer() || manifest["document_schema_version"] != 1)
        invalid("V3 文档 schema 版本不受支持");
    const std::set<std::string> supported = {"typed-values-v1", modeCapability(result.mode)};
    for (const char* field : {"required_capabilities", "optional_capabilities"}) {
        if (!manifest.contains(field) || !manifest[field].is_array() || manifest[field].size() > 64)
            invalid("V3 manifest 能力列表非法");
        std::set<std::string> seen;
        for (const auto& capability : manifest[field]) {
            if (!capability.is_string() || capability.get_ref<const std::string&>().empty() ||
                capability.get_ref<const std::string&>().size() > 128 ||
                !seen.insert(capability.get<std::string>()).second)
                invalid("V3 manifest 能力名称非法或重复");
            if (!supported.count(capability.get<std::string>())) {
                if (std::string(field) == "required_capabilities") invalid("V3 包含不支持的必需能力");
                result.readOnly = true;
            }
        }
        if (std::string(field) == "required_capabilities" && seen != supported)
            invalid("V3 manifest 缺少必需的基础能力");
    }
    for (const auto& item : manifest.items())
        if (item.key() != "document_schema_version" && item.key() != "required_capabilities" &&
            item.key() != "optional_capabilities") result.readOnly = true;
}

void appendModule(std::vector<uint8_t>& body, uint16_t id, const json& value, size_t& totalValues) {
    const size_t bound = fd::measureFppx3Value(value, &totalValues);
    if (body.size() + FPPX3_MODULE_HEADER_SIZE > FPPX3_MAX_BODY_BYTES ||
        bound > FPPX3_MAX_BODY_BYTES - body.size() - FPPX3_MODULE_HEADER_SIZE)
        throw fd::ImportResourceError("V3 模块总大小超过 16MiB 上限");
    fd::reserveImportBytes(bound * 2);
    const auto encoded = json::to_cbor(value);
    put16(body, id);
    put16(body, 1);
    body.push_back(FPPX3_MODULE_REQUIRED);
    put32(body, static_cast<uint32_t>(encoded.size()));
    body.insert(body.end(), encoded.begin(), encoded.end());
}

fppx_crypto::AesKeyBits aesBits(uint8_t algo) {
    return algo == 1 ? fppx_crypto::AesKeyBits::Aes128 : fppx_crypto::AesKeyBits::Aes256;
}

void deriveKeys(const std::string& password, const uint8_t* salt, uint32_t iterations,
                uint8_t algo, std::vector<uint8_t>& encryptionKey, std::vector<uint8_t>& macKey) {
    fd::checkImportCancelled();
    const size_t keySize = algo == 1 ? 16 : 32;
    const auto keys = fppx_crypto::pbkdf2HmacSha256(password, salt, 16, iterations, keySize + 32);
    fd::checkImportCancelled();
    if (keys.size() != keySize + 32) invalid("V3 密钥派生失败");
    encryptionKey.assign(keys.begin(), keys.begin() + keySize);
    macKey.assign(keys.begin() + keySize, keys.end());
}

bool readOnlyDocument(const json& document) {
    return document.is_object() && document.contains(FPPX3_READ_ONLY_KEY) &&
           document[FPPX3_READ_ONLY_KEY] != false;
}

void parseBody(const uint8_t* data, size_t size, Fppx2Result& result) {
    size_t position = 0, count = 0, totalValues = 0;
    std::set<uint16_t> seen;
    json manifest, document;
    json opaque = json::array();
    while (position < size) {
        fd::checkImportCancelled();
        if (++count > FPPX3_MAX_MODULES || size - position < FPPX3_MODULE_HEADER_SIZE)
            invalid("V3 模块数量超限或模块头被截断");
        const uint16_t id = u16(data + position), version = u16(data + position + 2);
        const uint8_t flags = data[position + 4];
        const uint32_t length = u32(data + position + 5);
        position += FPPX3_MODULE_HEADER_SIZE;
        if (!seen.insert(id).second || (flags & ~FPPX3_MODULE_REQUIRED) != 0 ||
            length > size - position) invalid("V3 模块重复、标志非法或长度越界");
        if (id >= 1 && id <= 3) {
            if (version != 1 || flags != FPPX3_MODULE_REQUIRED || id != count)
                invalid("V3 基础模块版本、必需标志或顺序非法");
            if (id == FPPX3_MODULE_DESCRIPTION && length > FPPX3_MAX_DESCRIPTION_BYTES + 9)
                throw fd::ImportResourceError("V3 描述超过 1MiB 上限");
            auto value = fd::parseFppx3Cbor(data + position, length, &totalValues);
            if (id == FPPX3_MODULE_MANIFEST) {
                validateManifest(value, result);
                manifest = std::move(value);
            } else if (id == FPPX3_MODULE_DESCRIPTION) {
                if (!value.is_string() || value.get_ref<const std::string&>().size() > FPPX3_MAX_DESCRIPTION_BYTES)
                    invalid("V3 描述必须是 1MiB 以内的文本");
                result.description = std::move(value.get_ref<std::string&>());
            } else document = std::move(value);
        } else {
            if (count <= 3) invalid("V3 基础模块缺失或顺序非法");
            if ((flags & FPPX3_MODULE_REQUIRED) != 0) invalid("V3 包含不支持的必需模块");
            result.readOnly = true;
            fd::reserveImportBytes(2048);
            opaque.push_back({{"id", id}, {"version", version}, {"size", length}});
        }
        position += length;
    }
    if (count < 3) invalid("V3 缺少必需模块");
    if (result.mode == FPPX2_MODE_NODE_EDITOR) fd::validateDocumentStructure(document, result.errors);
    else fd::validateQuickItemsStructure(document, result.errors);
    if (!result.errors.empty()) return;
    if (readOnlyDocument(document)) result.readOnly = true;
    if (result.readOnly) {
        result.warnings.push_back("文件包含未支持的可选信息，仅可读取；请保留原文件，不能安全重新保存");
        result.formatExtensions = {{"manifest", std::move(manifest)}, {"opaque_modules", std::move(opaque)}};
        if (result.mode == FPPX2_MODE_NODE_EDITOR) document[FPPX3_READ_ONLY_KEY] = true;
    }
    if (result.mode == FPPX2_MODE_NODE_EDITOR) result.graph = std::move(document);
    else result.quickItems = std::move(document);
}

} // namespace

Fppx2Result fppx3Export(const json& params) try {
    fd::ImportScope scope;
    fd::checkImportCancelled();
    auto result = v3Result();
    if (!params.is_object()) invalid("导出参数必须是对象");
    const auto path = params.value("path", std::string());
    if (path.empty() || path.find('\0') != std::string::npos) invalid("缺少保存路径或路径包含 NUL");
    const auto mode = params.value("mode", json(FPPX2_MODE_NODE_EDITOR));
    if (!mode.is_number_integer() || (mode != 1 && mode != 2)) invalid("不支持的 V3 配置模式");
    result.mode = mode.get<int>();
    result.description = params.value("description", std::string());
    if (result.description.size() > FPPX3_MAX_DESCRIPTION_BYTES)
        throw fd::ImportResourceError("V3 描述超过 1MiB 上限");
    result.encrypted = params.value("encrypted", false);
    const auto password = params.value("password", std::string());
    const char* documentField = result.mode == 1 ? "graph" : "quick_items";
    if (!params.contains(documentField)) invalid("缺少 V3 文档数据");
    const auto& document = params[documentField];
    if ((params.contains("read_only") && params["read_only"] != false) || readOnlyDocument(document) ||
        (params.contains("format_extensions") && !params["format_extensions"].empty()))
        invalid("只读 V3 扩展不能安全重新保存，请保留原文件");
    // Validate the value domain first, then schema, without normalizing any data.
    fd::measureFppx3Value(document);
    if (result.mode == 1) fd::validateDocumentStructure(document, result.errors);
    else fd::validateQuickItemsStructure(document, result.errors);
    if (!result.errors.empty()) return result;

    std::vector<uint8_t> body;
    size_t totalValues = 0;
    appendModule(body, FPPX3_MODULE_MANIFEST, defaultManifest(result.mode), totalValues);
    appendModule(body, FPPX3_MODULE_DESCRIPTION, result.description, totalValues);
    appendModule(body, FPPX3_MODULE_DOCUMENT, document, totalValues);
    uint8_t algo = 0;
    std::array<uint8_t, 16> salt{}, iv{};
    std::vector<uint8_t> encryptionKey, macKey;
    if (result.encrypted) {
        if (password.empty()) invalid("已启用加密但未提供口令");
        const auto rawAlgo = params.value("encrypt_algo", json(FPPX2_ALGO_AES256_CBC));
        if (!rawAlgo.is_number_integer() || (rawAlgo != 1 && rawAlgo != 2)) invalid("不支持的 V3 加密算法");
        algo = rawAlgo.get<uint8_t>();
        if (!fppx_crypto::randomBytes(salt.data(), salt.size()) || !fppx_crypto::randomBytes(iv.data(), iv.size()))
            invalid("无法获取密码学安全随机数");
        deriveKeys(password, salt.data(), FPPX2_PBKDF2_ITERS_DESKTOP, algo, encryptionKey, macKey);
        fd::reserveImportBytes(body.size() + 16);
        std::vector<uint8_t> cipher;
        if (!fppx_crypto::aesCbcEncrypt(aesBits(algo), encryptionKey.data(), iv.data(),
                                      body.data(), body.size(), cipher)) invalid("V3 加密失败");
        body = std::move(cipher);
    }
    fd::reserveImportBytes(body.size() + 128);
    std::vector<uint8_t> file;
    file.reserve(FPPX3_HEADER_SIZE + 32 + body.size() + FPPX3_TAG_SIZE);
    file.insert(file.end(), std::begin(FPPX_MAGIC), std::end(FPPX_MAGIC));
    file.push_back(FPPX3_MARKER);
    put16(file, FPPX3_VERSION);
    file.push_back(static_cast<uint8_t>(result.mode));
    file.push_back(algo);
    file.push_back(algo ? FPPX2_KDF_PBKDF2_SHA256 : 0);
    put32(file, algo ? FPPX2_PBKDF2_ITERS_DESKTOP : 0);
    file.push_back(algo ? 16 : 0);
    file.push_back(algo ? 16 : 0);
    put32(file, static_cast<uint32_t>(body.size()));
    if (algo) {
        file.insert(file.end(), salt.begin(), salt.end());
        file.insert(file.end(), iv.begin(), iv.end());
    }
    file.insert(file.end(), body.begin(), body.end());
    uint8_t tag[FPPX3_TAG_SIZE];
    if (algo) fppx_crypto::hmacSha256(macKey.data(), macKey.size(), file.data(), file.size(), tag);
    else fppx_crypto::sha256(file.data(), file.size(), tag);
    file.insert(file.end(), std::begin(tag), std::end(tag));

    const std::lock_guard<std::mutex> lock(fd::exportPublicationMutex());
    fd::PendingExport pending(std::filesystem::u8path(path));
    std::string error;
    if (!pending.write(file, error)) invalid(error);
    // Private sibling file must round-trip exactly before the destination changes.
    auto verified = fppx3Import(pending.path(), true, password);
    if (!verified.success || verified.readOnly || verified.mode != result.mode ||
        verified.description != result.description ||
        (result.mode == 1 ? verified.graph : verified.quickItems) != document)
        invalid("V3 导出自校验失败，原文件未更改" +
                (verified.errors.empty() ? std::string() : ": " + verified.errors.front()));
    fd::checkImportCancelled();
    if (!pending.commit(error)) invalid(error);
    result.success = true;
    return result;
} catch (const std::exception& error) {
    auto result = v3Result();
    result.errors.push_back(error.what());
    return result;
}

Fppx2Result fppx3Import(const std::string& path, bool force, const std::string& password) try {
    fd::ImportScope scope;
    fd::checkImportCancelled();
    auto result = v3Result();
    result.importBudgetLease = scope.lease();
    result.forced = force;
    if (path.empty() || path.find('\0') != std::string::npos) invalid("导入路径为空或包含 NUL");
    std::ifstream input(std::filesystem::u8path(path), std::ios::binary);
    if (!input) invalid("无法打开文件: " + path);
    input.seekg(0, std::ios::end);
    const auto fileSize = input.tellg();
    const size_t maximumFile = FPPX3_MAX_BODY_BYTES + 16 + FPPX3_HEADER_SIZE + 32 + FPPX3_TAG_SIZE;
    if (fileSize < static_cast<std::streamoff>(FPPX3_HEADER_SIZE + FPPX3_TAG_SIZE) ||
        fileSize > static_cast<std::streamoff>(maximumFile)) invalid("V3 文件被截断或超过大小上限");
    input.seekg(0, std::ios::beg);
    std::array<uint8_t, FPPX3_HEADER_SIZE> header{};
    input.read(reinterpret_cast<char*>(header.data()), header.size());
    if (!input || std::memcmp(header.data(), FPPX_MAGIC, 4) != 0 || header[4] != FPPX3_MARKER ||
        u16(header.data() + 5) != FPPX3_VERSION) invalid("不是受支持的 FPPX V3 文件");
    result.mode = header[7];
    const uint8_t algo = header[8], kdf = header[9], saltSize = header[14], ivSize = header[15];
    const uint32_t iterations = u32(header.data() + 10), bodySize = u32(header.data() + 16);
    if (result.mode != 1 && result.mode != 2) invalid("不支持的 V3 配置模式");
    if (algo > 2) invalid("不支持的 V3 加密算法");
    result.encrypted = algo != 0;
    if ((!algo && (kdf != 0 || iterations != 0 || saltSize != 0 || ivSize != 0)) ||
        (algo && (kdf != FPPX2_KDF_PBKDF2_SHA256 || iterations == 0 ||
                  iterations > FPPX2_PBKDF2_ITERS_MAX || saltSize != 16 || ivSize != 16)))
        invalid("V3 加密参数非法");
    if (bodySize == 0 || bodySize > FPPX3_MAX_BODY_BYTES + (algo ? 16 : 0) ||
        (algo && bodySize % 16 != 0)) invalid("V3 数据区长度非法");
    const size_t bodyStart = FPPX3_HEADER_SIZE + saltSize + ivSize;
    const size_t tagStart = bodyStart + bodySize;
    if (tagStart + FPPX3_TAG_SIZE != static_cast<size_t>(fileSize)) invalid("V3 文件长度不匹配或含尾随数据");
    fd::reserveImportBytes(static_cast<size_t>(fileSize));
    std::vector<uint8_t> file(static_cast<size_t>(fileSize));
    std::copy(header.begin(), header.end(), file.begin());
    for (size_t position = header.size(); position < file.size();) {
        fd::checkImportCancelled();
        const size_t count = (std::min)(size_t(32768), file.size() - position);
        input.read(reinterpret_cast<char*>(file.data() + position), static_cast<std::streamsize>(count));
        if (!input) invalid("读取 V3 文件失败");
        position += count;
    }
    if (input.peek() != std::char_traits<char>::eof()) invalid("V3 文件在读取时发生变化");
    if (algo && password.empty()) { result.needPassword = true; return result; }
    std::vector<uint8_t> encryptionKey, macKey;
    uint8_t tag[FPPX3_TAG_SIZE];
    if (algo) {
        deriveKeys(password, file.data() + FPPX3_HEADER_SIZE, iterations, algo, encryptionKey, macKey);
        fppx_crypto::hmacSha256(macKey.data(), macKey.size(), file.data(), tagStart, tag);
    } else fppx_crypto::sha256(file.data(), tagStart, tag);
    if (!fppx_crypto::constantTimeEquals(tag, file.data() + tagStart, FPPX3_TAG_SIZE))
        invalid(algo ? "口令错误，或文件已损坏 / 被篡改" : "V3 SHA-256 完整性校验失败");
    fd::checkImportCancelled();
    std::vector<uint8_t> plain;
    const uint8_t* body = file.data() + bodyStart;
    size_t plainSize = bodySize;
    if (algo) {
        // No decryption and no semantic-module parsing occurs before the MAC above.
        fd::reserveImportBytes(bodySize);
        if (!fppx_crypto::aesCbcDecrypt(aesBits(algo), encryptionKey.data(),
                file.data() + FPPX3_HEADER_SIZE + saltSize, body, bodySize, plain))
            invalid("口令错误，或文件已损坏 / 被篡改");
        body = plain.data();
        plainSize = plain.size();
    }
    if (plainSize > FPPX3_MAX_BODY_BYTES) invalid("V3 明文超过大小上限");
    parseBody(body, plainSize, result);
    if (!result.errors.empty()) return result;
    fd::checkImportCancelled();
    result.success = true;
    return result;
} catch (const std::exception& error) {
    auto result = v3Result();
    result.errors.push_back(error.what());
    return result;
}

} // namespace ffmpegpp
