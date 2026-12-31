# sable-face-frames, which gives face unlock the front camera's pictures. The
# Camera app's build has libcamera, so it is built and installed with that.
add_executable(sable-face-frames ${CMAKE_CURRENT_LIST_DIR}/frames.cpp)
set_target_properties(sable-face-frames PROPERTIES CXX_STANDARD 20 AUTOMOC OFF AUTOUIC OFF AUTORCC OFF)
target_link_libraries(sable-face-frames PRIVATE PkgConfig::LIBCAMERA)
add_dependencies(camera sable-face-frames)
install(TARGETS sable-face-frames RUNTIME DESTINATION libexec)
