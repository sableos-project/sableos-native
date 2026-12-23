# Music App - Audio player

set(APP_NAME music)

file(GLOB_RECURSE QML_FILES FOLLOW_SYMLINKS
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
)
list(FILTER QML_FILES EXCLUDE REGEX "/tests/")

add_marathon_app(${APP_NAME}
    URI "MarathonApp.Music"
    VERSION "1.0"
    QML_FILES ${QML_FILES}
    RESOURCES sable/fonts/MediaIcons.ttf sable/fonts/MediaIconsFill.ttf
        sable/ui/fonts/SableIcons.ttf
)

install_keel_actions(${APP_NAME} keel-actions.json)
