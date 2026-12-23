set(APP_NAME terminal)

file(GLOB_RECURSE QML_FILES
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
)
file(GLOB _sable
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)
list(APPEND QML_FILES ${_sable})
list(REMOVE_DUPLICATES QML_FILES)
list(FILTER QML_FILES EXCLUDE REGEX "/tests/")

add_marathon_app(${APP_NAME}
    URI "MarathonApp.Terminal"
    VERSION "1.0"
    QML_FILES ${QML_FILES}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)

install_keel_actions(${APP_NAME} keel-actions.json)
