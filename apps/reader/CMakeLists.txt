# Reader: books, on what sabled reads of them.

file(GLOB _pages
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)

add_marathon_app(reader
    URI "MarathonApp.Reader"
    VERSION "1.0"
    QML_FILES ${_pages}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)
