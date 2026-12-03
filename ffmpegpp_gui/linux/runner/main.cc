#include "my_application.h"
#include "preview_child.h"
#include "renderer_policy.h"

#include <cstring>

int main(int argc, char** argv) {
  if (argc > 1 && std::strcmp(argv[1], "--ffmpegpp-preview-child") == 0) {
    return ffmpegpp_run_preview_child(argc, argv);
  }
  // Select the no-GPU default before GTK/Flutter can start worker threads.
  ffmpegpp::linux_renderer::ConfigureDefaultRenderer();
  bool is_panel_process = false;
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "ffmpegpp-panel-v1") == 0) {
      is_panel_process = true;
      break;
    }
  }
  g_autoptr(MyApplication) app = my_application_new(is_panel_process);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
