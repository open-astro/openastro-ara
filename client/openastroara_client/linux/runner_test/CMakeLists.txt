# Tests of the parts of ../runner that need no Flutter. They build in seconds,
# apart from the app:
#   cmake -G Ninja -S linux/runner_test -B <a folder>
#   cmake --build <a folder> && ctest -j 4 --test-dir <a folder> --output-on-failure
cmake_minimum_required(VERSION 3.13)
project(runner_test LANGUAGES CXX)
enable_testing()

find_package(PkgConfig REQUIRED)
pkg_check_modules(GSTREAMER REQUIRED IMPORTED_TARGET gstreamer-1.0)

add_executable(alarm_sound_look_test
  "alarm_sound_look_test.cc"
  "../runner/alarm_sound_look.cc"
)
target_compile_features(alarm_sound_look_test PRIVATE cxx_std_14)
target_compile_options(alarm_sound_look_test PRIVATE -Wall -Werror)
target_include_directories(alarm_sound_look_test PRIVATE "../runner")
target_link_libraries(alarm_sound_look_test PRIVATE PkgConfig::GSTREAMER)

# Each case in a process of its own: a look that hangs goes with it, and has to.
foreach(case
    hangs slow many-asks fresh-look few-threads old-look slow-old-look
    which-output)
  add_test(NAME alarm-sound/${case}
    COMMAND alarm_sound_look_test -p /alarm-sound/${case})
  set_tests_properties(alarm-sound/${case} PROPERTIES TIMEOUT 20)
endforeach()
