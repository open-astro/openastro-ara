/* For the Linux smoke (#1204): says when the sky's web process starts, and when it
 * takes itself down in place of being ended. That is where NVIDIA's driver crashes,
 * and no computer of the smoke has such a card. linux-smoke-close.py loads this. */
#include <string.h>
#include <unistd.h>

static void say(const char *what) {
  char program[4096];
  ssize_t size = readlink("/proc/self/exe", program, sizeof program - 1);
  if (size < 0) return;
  program[size] = 0;
  if (strstr(program, "WebKitWebProcess") == NULL) return;
  if (write(2, what, strlen(what)) < 0) return;
}

__attribute__((constructor)) static void up(void) { say("smoke: the web process is up\n"); }
__attribute__((destructor)) static void down(void) { say("smoke: the web process took itself down\n"); }
