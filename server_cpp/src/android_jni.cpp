#include "ffmpegpp_exports.h"

#include <jni.h>
#include <cstring>
#include <limits>
#include <memory>
#include <string>

// Byte arrays preserve standard UTF-8, including non-BMP paths. JNI strings use
// modified UTF-8, which the backend's strict JSON decoder would reject.
extern "C" JNIEXPORT jint JNICALL
Java_com_ffmpegpp_ffmpegpp_1gui_NativeTransport_start(JNIEnv*, jobject) {
    return ffmpegpp_init();
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ffmpegpp_ffmpegpp_1gui_NativeTransport_send(JNIEnv* env, jobject, jbyteArray request) try {
    if (!request) return -1;
    const auto size = env->GetArrayLength(request);
    std::string bytes(static_cast<std::size_t>(size), '\0');
    env->GetByteArrayRegion(request, 0, size, reinterpret_cast<jbyte*>(bytes.data()));
    if (env->ExceptionCheck() || bytes.find('\0') != std::string::npos) return -1;
    return ffmpegpp_request(bytes.c_str());
} catch (...) {
    return -1;
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_ffmpegpp_ffmpegpp_1gui_NativeTransport_poll(JNIEnv* env, jobject) {
    const std::unique_ptr<char, decltype(&ffmpegpp_free)> line(ffmpegpp_poll(), ffmpegpp_free);
    if (!line) return nullptr;
    const auto length = std::strlen(line.get());
    if (length > static_cast<std::size_t>(std::numeric_limits<jsize>::max())) {
        env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), "Oversized native response");
        return nullptr;
    }
    const auto size = static_cast<jsize>(length);
    const auto bytes = env->NewByteArray(size);
    if (bytes) env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<const jbyte*>(line.get()));
    return bytes;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ffmpegpp_ffmpegpp_1gui_NativeTransport_stop(JNIEnv*, jobject) {
    ffmpegpp_shutdown();
}
