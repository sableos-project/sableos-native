# Print To Go: the phone as a Wi-Fi printer, which sabled is.

file(GLOB _pages
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)

add_marathon_app(printtogo
    URI "MarathonApp.PrintToGo"
    VERSION "1.0"
    QML_FILES ${_pages}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)
