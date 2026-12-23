# Weather: marathon-weatherd's forecast (SableOS). Weather.js and Clock.js are
# links to the shell's.

file(GLOB _pages
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)

add_marathon_app(weather
    URI "MarathonApp.Weather"
    VERSION "1.0"
    QML_FILES ${_pages}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)
