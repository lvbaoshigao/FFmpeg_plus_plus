# UI 后端客户端接口

链接目标 `ffmpegpp_backend`，包含 [backend_client.h](backend_client.h)，使用 `ffmpegpp::backend` 命名空间。客户端通过现有 C ABI 调用原样后端，不实现媒体处理或 FPPX 加解密。

## 生命周期与线程

应用保留一个共享 `CAbiBackend`。`init()` 初始化原生会话；再次调用会先结束旧会话、失败终结旧请求，再重新初始化。`shutdown()` 停止接收请求、终结待完成请求、等待唯一轮询线程退出，最后释放原生资源。

同一存活对象的初始化、关闭、请求提交和 `libraryPath()` 访问使用共同的生命周期同步。请求不会在登记和提交之间跨越重新初始化。状态锁与 FFI 锁不同时持有；等待线程退出前释放状态锁。轮询返回的缓冲区由原生 free 函数释放后，客户端才可卸载动态库。

调用方必须在销毁客户端前停止并等待所有外部调用线程。不得一边析构一边继续调用对象。原生 poll 按 ABI 约定应为非阻塞；违反该约定的动态库可能使关闭等待无法结束。多个客户端同时控制同一原生全局会话不属于本接口的使用模型。

原生轮询取不到消息时，空闲会话最多等待 50 毫秒，有待处理请求时最多等待 5 毫秒，并以最早请求截止时间缩短等待。请求提交或关闭会唤醒等待；队列有消息时连续读取，不逐条休眠。响应在轮询和解析后、完成对应请求前重检截止时间，逾期响应返回 timeout。超时只终结本地 future，不额外发送原生取消命令。

## 请求与结果

`request(json, timeout)` 返回 `BackendFuture`，默认时限为 30 秒。GUI 线程不得直接等待可能较慢的请求；在工作线程等待，再通过 queued 回调更新界面。客户端和依赖服务应保留到工作结束。

请求必须是完整 JSON 根对象，具有非空字符串根 `id`。嵌套的 `params.id` 不参与登记；无效请求返回 `invalid_response`，重复的待完成 ID 返回 `duplicate_id`。结果以 `BackendResult::ok()` 判断，分别读取 response 或 error；错误包括 transport_error、timeout、request_rejected、backend_unavailable、shutdown、invalid_response 和 duplicate_id。每条已登记请求只由一个完成或终结路径拥有。

响应也解析完整 JSON 根对象，只读取根字符串 `id`、`type` 和 `error`，不扫描嵌套对象。`BackendResponse::json` 保留原始响应文本，不重新排序或序列化。合法转义键、Unicode 与 surrogate pair 按解析后的根 ID 关联。无关联或非法响应不误完成其他请求；原请求保留至合法响应、超时或会话终结。

根 ready、progress、audit 事件不完成待处理请求。根 transport_error 终结全部待处理请求并关闭接收，文案取根字符串 error 或默认值；随后可调用 init 恢复。嵌套事件字段不改变路由或会话状态。`FakeBackend` 遵守同一关联规则，用于确定性错误注入。

## 集成与回归

`libraryPath()` 返回当前客户端实际使用的库路径。开发测试可以显式指定库；安装产品按自身前缀加载配套库，使用 `--backend-check` 验证实际路径和 ping。

`backend_client` 自动回归同时覆盖 Fake、受控动态 C ABI 和有 `FFMPEGPP_LIB` 时的原生调用。受控传输测试用于请求关联、并发、超时和错误恢复；真实媒体、FPPX 或插件元数据能力须分别使用原生后端验证。线程检测器只覆盖实际插桩的客户端及测试范围，不证明未插桩后端内部的所有并发行为。
