# Vault: private, offline and frozen apps; the shell enforces it.

file(GLOB _pages
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)

add_marathon_app(vault
    URI "MarathonApp.Vault"
    VERSION "1.0"
    QML_FILES ${_pages}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)
