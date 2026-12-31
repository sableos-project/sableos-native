

set(APP_NAME camera)

file(GLOB_RECURSE QML_FILES FOLLOW_SYMLINKS
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
)
list(FILTER QML_FILES EXCLUDE REGEX "/tests/")
set_source_files_properties(Settings.qml CameraConfigs.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)


set(SOURCES
    src/SoftwareVideoOutput.cpp
    src/SoftwareVideoOutput.h
    src/CameraController.cpp
    src/CameraController.h
    src/CameraSession.cpp
    src/CameraSession.h
    src/backend/CameraPolicy.h
    src/backend/Q25PhotoProcessing.h
    src/backend/QrPayload.h
    src/Level.cpp
    src/Level.h
    src/Recorder.cpp
    src/Recorder.h
)

add_marathon_app(${APP_NAME}
    URI "MarathonApp.Camera"
    VERSION "1.0"
    QML_FILES ${QML_FILES}
    SOURCES ${SOURCES}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)


find_package(Qt6 REQUIRED COMPONENTS DBus)
find_package(PkgConfig REQUIRED)
pkg_check_modules(TURBOJPEG REQUIRED IMPORTED_TARGET libturbojpeg)
pkg_check_modules(GSTREAMER REQUIRED IMPORTED_TARGET gstreamer-1.0 gstreamer-app-1.0)
pkg_check_modules(LIBCAMERA REQUIRED IMPORTED_TARGET libcamera)
find_package(ZXing REQUIRED)
target_link_libraries(${APP_NAME} PRIVATE PkgConfig::TURBOJPEG PkgConfig::GSTREAMER
    PkgConfig::LIBCAMERA Qt6::DBus ZXing::ZXing)
# libcamera's headers take std::span.
set_target_properties(${APP_NAME} PROPERTIES CXX_STANDARD 20)
# Face unlock's pictures: it needs libcamera too.
include(${CMAKE_CURRENT_SOURCE_DIR}/../../sable/face/face.cmake)

install_keel_actions(${APP_NAME} keel-actions.json)
# The capture, settings and gallery QML is the Jolla Camera's (BSD-3-Clause).
install(FILES LICENSE.BSD-3-Clause DESTINATION "${MARATHON_APPS_DIR}/${APP_NAME}")
