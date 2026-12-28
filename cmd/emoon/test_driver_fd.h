#ifndef EMOON_TEST_DRIVER_FD_H
#define EMOON_TEST_DRIVER_FD_H
#include <fcntl.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

// Accept only a connected local stream socket supplied by the controller.
// A plain file, pipe, listener or network socket is not a test channel.
static inline int emoon_prepare_test_channel(int fd) {
  struct sockaddr_storage peer;
  socklen_t peer_len = sizeof(peer);
  int kind = 0;
  socklen_t kind_len = sizeof(kind);
  int flags = fcntl(fd, F_GETFD);
  if (flags < 0 ||
      getsockopt(fd, SOL_SOCKET, SO_TYPE, &kind, &kind_len) != 0 ||
      kind != SOCK_STREAM ||
      getpeername(fd, (struct sockaddr*)&peer, &peer_len) != 0 ||
      peer.ss_family != AF_UNIX) return 0;
  // Test authority must not leak into app-spawned subprocesses.
  return fcntl(fd, F_SETFD, flags | FD_CLOEXEC) == 0;
}
#endif
