
# Gallery App - Photo and video viewer

set(APP_NAME gallery)

file(GLOB QML_FILES
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/pages/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/cover/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)

add_marathon_app(${APP_NAME}
    URI "MarathonApp.Gallery"
    VERSION "1.0"
    QML_FILES ${QML_FILES}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)

install_keel_actions(${APP_NAME} keel-actions.json)
