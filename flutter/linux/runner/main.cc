#include <cstdlib>
#include <cstring>

#include "my_application.h"

int main(int argc, char** argv) {
  // Flutter 3.50's native Wayland subsurface renderer can deadlock when a
  // window is resized while the raster thread is waiting for the parent
  // surface commit. Prefer XWayland when it is available so the stable X11
  // renderer is used; pure Wayland sessions still fall back to Wayland.
  const char* wayland_display = std::getenv("WAYLAND_DISPLAY");
  const char* session_type = std::getenv("XDG_SESSION_TYPE");
  const bool wayland_session =
      (wayland_display != nullptr && wayland_display[0] != '\0') ||
      (session_type != nullptr && std::strcmp(session_type, "wayland") == 0);
  const char* display = std::getenv("DISPLAY");
  if (wayland_session && display != nullptr && display[0] != '\0' &&
      std::getenv("GDK_BACKEND") == nullptr) {
    setenv("GDK_BACKEND", "x11", 0);
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
