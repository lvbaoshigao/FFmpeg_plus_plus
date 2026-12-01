#ifndef FFMPEGPP_PREVIEW_CHILD_H_
#define FFMPEGPP_PREVIEW_CHILD_H_

#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <signal.h>
#include <sys/prctl.h>
#include <unistd.h>

// Internal host-owned audio preview launch mode. This executes no shell and
// grants no privilege. Its only purpose is to arm parent-death supervision
// before exec replaces this process with the configured FFmpeg executable.
inline int ffmpegpp_run_preview_child(int argc, char** argv) {
  if (argc < 4 || argv[2][0] < '0' || argv[2][0] > '9' ||
      argv[3][0] != '/') {
    std::fputs("Invalid supervised preview arguments\n", stderr);
    return 125;
  }
  errno = 0;
  char* end = nullptr;
  const long parsed = std::strtol(argv[2], &end, 10);
  if (errno != 0 || end == argv[2] || *end != '\0' || parsed <= 1 ||
      parsed > INT_MAX) {
    std::fputs("Invalid supervised preview parent\n", stderr);
    return 125;
  }
  const pid_t parent = static_cast<pid_t>(parsed);
  // Checking on both sides closes the race where the caller exits before the
  // kernel has armed PDEATHSIG. Do not run the media command if ownership moved.
  if (getppid() != parent || prctl(PR_SET_PDEATHSIG, SIGKILL) != 0 ||
      getppid() != parent) {
    std::fputs("Supervised preview parent is unavailable\n", stderr);
    return 125;
  }
  if (setsid() < 0 || getppid() != parent) {
    std::fputs("Cannot own supervised preview process group\n", stderr);
    return 125;
  }
  const int null_input = open("/dev/null", O_RDONLY | O_CLOEXEC);
  if (null_input < 0 || dup2(null_input, STDIN_FILENO) < 0) {
    if (null_input >= 0) close(null_input);
    return 125;
  }
  if (null_input != STDIN_FILENO) close(null_input);
  execv(argv[3], argv + 3);
  std::fputs("Cannot execute supervised preview media process\n", stderr);
  return 127;
}

#endif  // FFMPEGPP_PREVIEW_CHILD_H_
