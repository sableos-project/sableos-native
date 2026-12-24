# Sable Games: the rules and the drawing are core/, in Rust; src/ plays back
# what it draws and hands it keys, touches and time.

find_program(MARATHON_CARGO cargo REQUIRED)
find_package(Threads REQUIRED)
if(DEFINED ENV{CARGO_TARGET_DIR})
    set(_target "$ENV{CARGO_TARGET_DIR}")
else()
    set(_target "${CMAKE_CURRENT_BINARY_DIR}/cargo")
endif()
# For a cross build cargo is a wrapper that builds for the phone.
set(_core "${_target}/release/libsable_games.a")
file(GLOB_RECURSE _core_sources CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/core/src/*")
add_custom_command(OUTPUT "${_core}"
    COMMAND ${CMAKE_COMMAND} -E env "CARGO_TARGET_DIR=${_target}"
        "${MARATHON_CARGO}" build --release --locked
    DEPENDS ${_core_sources} core/Cargo.toml core/Cargo.lock
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/core"
    COMMENT "Building the games"
    USES_TERMINAL
    VERBATIM)
add_custom_target(games_core DEPENDS "${_core}")

file(GLOB _pages
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)
file(GLOB _pictures RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}" CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/pictures/*")

add_marathon_app(games
    URI "MarathonApp.Games"
    VERSION "1.0"
    QML_FILES ${_pages}
    SOURCES
        src/Core.h
        src/GameView.cpp
        src/GameView.h
        src/Playback.cpp
        src/Playback.h
    RESOURCES sable/ui/fonts/SableIcons.ttf ${_pictures}
)
add_dependencies(games games_core)
target_link_libraries(games PRIVATE "${_core}" Threads::Threads ${CMAKE_DL_LIBS})
