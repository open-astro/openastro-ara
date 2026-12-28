cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "planetarium_overlay.cc"
  "alarm_sound.cc"
  "alarm_sound_look.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# §36 Planetarium: the native WebKitGTK overlay (planetarium_overlay.cc) renders
# the embedded Stellarium page in its own GTK surface, on top of FlView. Requires
# libwebkit2gtk-4.1-dev (and libgtk-3-dev).
pkg_check_modules(WEBKIT REQUIRED IMPORTED_TARGET webkit2gtk-4.1)

# The look at GStreamer before an alarm plays (alarm_sound_look.cc, tested in
# ../runner_test). audioplayers_linux links the same library.
pkg_check_modules(ALARM_SOUND REQUIRED IMPORTED_TARGET gstreamer-1.0)

# Add dependency libraries. Add any application-specific dependencies here.
# libgcc_s stands before flutter. libflutter_linux_gtk.so exports some of the
# _Unwind_* functions, and the first library in this list wins: C++ then gets
# half of them from there and half from libgcc_s, and an error that a plugin
# throws and catches ends the app. scripts/check-linux-smoke.py checks this.
target_link_libraries(${BINARY_NAME} PRIVATE
  "-Wl,--push-state,--no-as-needed,-lgcc_s,--pop-state")
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::WEBKIT)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::ALARM_SOUND)
# dlopen of libgbm.so.1 in planetarium_overlay.cc (#1200 DMABUF probe).
target_link_libraries(${BINARY_NAME} PRIVATE ${CMAKE_DL_LIBS})

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
