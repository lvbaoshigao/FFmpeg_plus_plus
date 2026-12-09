#pragma once

#ifdef _WIN32
  #ifdef FFMPEGPP_BUILDING_DLL
    #define FFMPEGPP_API __declspec(dllexport)
  #else
    #define FFMPEGPP_API __declspec(dllimport)
  #endif
#else
  #define FFMPEGPP_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif
    // 启动工作线程，返回 0 表示成功
    FFMPEGPP_API int ffmpegpp_init(void);

    // 推送 JSON 请求（UTF-8），返回 0 表示成功
    FFMPEGPP_API int ffmpegpp_request(const char* json_utf8);

    // 非阻塞取下一条 JSON 响应，无数据时返回 NULL
    // 调用者必须用 ffmpegpp_free 释放返回的字符串
    FFMPEGPP_API char* ffmpegpp_poll(void);

    // 释放 ffmpegpp_poll 返回的字符串
    FFMPEGPP_API void ffmpegpp_free(char* ptr);

    // 停止并等待工作线程，释放会话资源；可重复调用。
    // 宿主必须先停止并等待其它 FFI 调用，再在库仍加载时调用本函数，
    // 最后才可卸载库或离开 main。不要依赖进程/库的静态析构顺序。
    // JSON action=shutdown 只发送停止信号，不能替代本函数的 join/清理。
    FFMPEGPP_API void ffmpegpp_shutdown(void);
#ifdef __cplusplus
}
#endif
