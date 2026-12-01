// Standalone GLib ownership regression. Compile against Flutter Linux headers
// and libflutter_linux_gtk.so; no display server or Flutter engine is required.
#include <flutter_linux/flutter_linux.h>
#include <cstdarg>
#include <cstdio>

static int responses_created = 0;
static int responses_finalized = 0;
static FlMethodResponse* tracked_finish(FlMethodChannel*, GAsyncResult*, GError**);
#define fl_method_channel_invoke_method_finish tracked_finish
#include "../window_channel_plugin.cc"
#undef fl_method_channel_invoke_method_finish

static FlMethodResponse* tracked_finish(FlMethodChannel* channel,
                                        GAsyncResult* result, GError** error) {
  auto* response = fl_method_channel_invoke_method_finish(channel, result, error);
  if (response) {
    ++responses_created;
    g_object_weak_ref(G_OBJECT(response), [](gpointer, GObject*) {
      ++responses_finalized;
    }, nullptr);
  }
  return response;
}

struct FakeHost {
  GObject parent;
  FlBinaryMessengerMessageHandler handler;
  gpointer handler_data;
  GDestroyNotify handler_destroy;
};
struct FakeHostClass { GObjectClass parent; };
static void messenger_init(FlBinaryMessengerInterface*);
static void registrar_init(FlPluginRegistrarInterface*);
G_DEFINE_TYPE_WITH_CODE(FakeHost, fake_host, G_TYPE_OBJECT,
  G_IMPLEMENT_INTERFACE(fl_binary_messenger_get_type(), messenger_init)
  G_IMPLEMENT_INTERFACE(fl_plugin_registrar_get_type(), registrar_init))

static void clear_handler(FakeHost* self) {
  const auto destroy = self->handler_destroy;
  const auto data = self->handler_data;
  self->handler = nullptr;
  self->handler_data = nullptr;
  self->handler_destroy = nullptr;
  if (destroy) destroy(data);
}
static void fake_host_dispose(GObject* object) {
  clear_handler(reinterpret_cast<FakeHost*>(object));
  G_OBJECT_CLASS(fake_host_parent_class)->dispose(object);
}
static void fake_host_class_init(FakeHostClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = fake_host_dispose;
}
static void fake_host_init(FakeHost*) {}
static void set_handler(FlBinaryMessenger* messenger, const gchar*,
                        FlBinaryMessengerMessageHandler handler, gpointer data,
                        GDestroyNotify destroy) {
  auto* self = reinterpret_cast<FakeHost*>(messenger);
  clear_handler(self);
  self->handler = handler;
  self->handler_data = data;
  self->handler_destroy = destroy;
}
static gboolean send_response(FlBinaryMessenger*,
                              FlBinaryMessengerResponseHandle*, GBytes*,
                              GError**) { return TRUE; }
static void send_on_channel(FlBinaryMessenger* messenger, const gchar*, GBytes*,
                            GCancellable* cancellable,
                            GAsyncReadyCallback callback, gpointer data) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlValue) value = fl_value_new_int(42);
  GBytes* bytes = FL_METHOD_CODEC_GET_CLASS(codec)->encode_success_envelope(
      FL_METHOD_CODEC(codec), value, nullptr);
  GTask* task = g_task_new(messenger, cancellable, callback, data);
  g_task_return_pointer(task, bytes, reinterpret_cast<GDestroyNotify>(g_bytes_unref));
  g_object_unref(task);
}
static GBytes* send_finish(FlBinaryMessenger*, GAsyncResult* result, GError** error) {
  return static_cast<GBytes*>(g_task_propagate_pointer(G_TASK(result), error));
}
static void messenger_init(FlBinaryMessengerInterface* iface) {
  iface->set_message_handler_on_channel = set_handler;
  iface->send_response = send_response;
  iface->send_on_channel = send_on_channel;
  iface->send_on_channel_finish = send_finish;
}
static FlBinaryMessenger* get_messenger(FlPluginRegistrar* registrar) {
  return FL_BINARY_MESSENGER(registrar);
}
static void registrar_init(FlPluginRegistrarInterface* iface) {
  iface->get_messenger = get_messenger;
}
static void incoming(FakeHost* host, const char* method, FlValue* args) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(GBytes) bytes = FL_METHOD_CODEC_GET_CLASS(codec)->encode_method_call(
      FL_METHOD_CODEC(codec), method, args, nullptr);
  g_autoptr(FlBinaryMessengerResponseHandle) response =
      FL_BINARY_MESSENGER_RESPONSE_HANDLE(g_object_new(
          fl_binary_messenger_response_handle_get_type(), nullptr));
  host->handler(FL_BINARY_MESSENGER(host), "mixin.one/desktop_multi_window/channels",
                bytes, response, host->handler_data);
}
static void mark_finalized(gpointer data, GObject*) {
  *static_cast<bool*>(data) = true;
}
int main() {
  for (int cycle = 0; cycle < 100; ++cycle) {
    auto* first = static_cast<FakeHost*>(g_object_new(fake_host_get_type(), nullptr));
    auto* second = static_cast<FakeHost*>(g_object_new(fake_host_get_type(), nullptr));
    window_channel_plugin_register_with_registrar(FL_PLUGIN_REGISTRAR(first));
    window_channel_plugin_register_with_registrar(FL_PLUGIN_REGISTRAR(second));
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "channel", fl_value_new_string("first-private"));
    fl_value_set_string_take(args, "mode", fl_value_new_string("unidirectional"));
    incoming(first, "registerMethodHandler", args);
    auto* first_plugin = ChannelRegistry::GetInstance().GetTarget("first-private", nullptr);
    fl_value_set_string_take(args, "channel", fl_value_new_string("second-private"));
    incoming(second, "registerMethodHandler", args);
    auto* second_plugin = ChannelRegistry::GetInstance().GetTarget("second-private", nullptr);
    fl_value_set_string_take(args, "channel", fl_value_new_string("ownership-test"));
    fl_value_set_string_take(args, "mode", fl_value_new_string("bidirectional"));
    incoming(first, "registerMethodHandler", args);
    incoming(second, "registerMethodHandler", args);
    g_assert_nonnull(first_plugin);
    g_assert_nonnull(second_plugin);
    bool first_gone = false, second_gone = false;
    bool first_channel_gone = false, second_channel_gone = false;
    g_object_weak_ref(G_OBJECT(first_plugin), mark_finalized, &first_gone);
    g_object_weak_ref(G_OBJECT(second_plugin), mark_finalized, &second_gone);
    g_object_weak_ref(G_OBJECT(first->handler_data), mark_finalized, &first_channel_gone);
    g_object_weak_ref(G_OBJECT(second->handler_data), mark_finalized, &second_channel_gone);
    for (int call = 0; call < 100; ++call) incoming(first, "invokeMethod", args);
    // Half the engine pairs close with RPC replies still queued.
    if (cycle % 2) {
      while (g_main_context_pending(nullptr)) g_main_context_iteration(nullptr, FALSE);
    }
    clear_handler(first);
    clear_handler(second);
    while (g_main_context_pending(nullptr)) g_main_context_iteration(nullptr, FALSE);
    g_assert_true(first_gone);
    g_assert_true(second_gone);
    g_assert_true(first_channel_gone);
    g_assert_true(second_channel_gone);
    g_assert_false(ChannelRegistry::GetInstance().HasRegistrations("ownership-test"));
    g_object_unref(first);
    g_object_unref(second);
  }
  g_assert_cmpint(responses_created, ==, 10000);
  g_assert_cmpint(responses_finalized, ==, responses_created);
  std::printf("PASS: 100 engine pairs, 10000 RPC responses finalized, no retained plugins/channels\n");
}
