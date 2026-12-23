# Contacts: the address book on its own (SableOS). Phone.js and sable/ are
# links into Phone, which shares the pages.

file(GLOB _pages
    "${CMAKE_CURRENT_SOURCE_DIR}/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/sable/ui/*.js"
)
list(FILTER _pages EXCLUDE REGEX "/(PhonePage|DialPad)\\.qml$")

add_marathon_app(contacts
    URI "MarathonApp.Contacts"
    VERSION "1.0"
    QML_FILES ${_pages}
    RESOURCES sable/ui/fonts/SableIcons.ttf
)
