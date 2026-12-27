/* For the Linux smoke (#1202): a graphics card that opens and then can't make a
 * buffer. linux-smoke-container.sh loads this before the app; the render node
 * is a plain file there. The app looks these functions up with dlsym, so that
 * is what is replaced. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <unistd.h>

static void *create_device(int fd) {
  (void)fd;
  return "a card";
}

static void destroy_device(void *device) { (void)device; }

static void *create_bo(void) {
  static const char said[] = "smoke: gbm_bo_create refused\n";
  if (write(2, said, sizeof said - 1) < 0) return NULL;
  return NULL;
}

void *dlsym(void *library, const char *name) {
  if (strcmp(name, "gbm_create_device") == 0) return (void *)create_device;
  if (strcmp(name, "gbm_device_destroy") == 0) return (void *)destroy_device;
  if (strcmp(name, "gbm_bo_create") == 0) return (void *)create_bo;
  void *(*real)(void *, const char *) = dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.34");
  return real(library, name);
}
