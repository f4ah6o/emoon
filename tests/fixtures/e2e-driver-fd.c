#define _POSIX_C_SOURCE 200809L
#include "../../cmd/emoon/test_driver_fd.h"
#include <assert.h>
#include <netinet/in.h>
#include <stdio.h>
int main(void) {
  int pair[2], pipefd[2];
  assert(!emoon_prepare_test_channel(-1));
  assert(pipe(pipefd) == 0);
  assert(!emoon_prepare_test_channel(pipefd[0]));
  close(pipefd[0]); close(pipefd[1]);
  assert(socketpair(AF_UNIX, SOCK_DGRAM, 0, pair) == 0);
  assert(!emoon_prepare_test_channel(pair[0]));
  close(pair[0]); close(pair[1]);
  int unconnected = socket(AF_UNIX, SOCK_STREAM, 0);
  assert(unconnected >= 0);
  assert(!emoon_prepare_test_channel(unconnected));
  close(unconnected);
  int network = socket(AF_INET, SOCK_STREAM, 0);
  assert(network >= 0);
  assert(!emoon_prepare_test_channel(network));
  struct sockaddr_in address = {0};
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  assert(bind(network, (struct sockaddr*)&address, sizeof(address)) == 0);
  assert(listen(network, 1) == 0);
  socklen_t address_len = sizeof(address);
  assert(getsockname(network, (struct sockaddr*)&address, &address_len) == 0);
  int client = socket(AF_INET, SOCK_STREAM, 0);
  assert(client >= 0);
  assert(connect(client, (struct sockaddr*)&address, address_len) == 0);
  int server = accept(network, NULL, NULL);
  assert(server >= 0);
  assert(!emoon_prepare_test_channel(client));
  assert(!emoon_prepare_test_channel(server));
  close(client); close(server); close(network);
  FILE *file = tmpfile();
  assert(file != NULL);
  assert(!emoon_prepare_test_channel(fileno(file)));
  fclose(file);
  assert(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
  assert(emoon_prepare_test_channel(pair[0]));
  assert(fcntl(pair[0], F_GETFD) & FD_CLOEXEC);
  close(pair[0]); close(pair[1]);
  puts("E2E test channel rejects missing, non-socket, datagram, unconnected and network FDs");
  return 0;
}
