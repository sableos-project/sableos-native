# SableOS Native's QML for Marathon's shell. Included by shell/CMakeLists.txt
# just after its QML_FILES list (sable/docs/HOOKS.md): the files join the
# MarathonOS.Shell module, as if they lay in shell/qml/sable/.

set(_sable_shell_dir ${CMAKE_CURRENT_LIST_DIR})

foreach(_file SableLook SableProfiles SableSystemMenu SablePermission SablePower SableShare SableWaitingCall SableRinging SableQuick SablePrivacyScreen SableWordBar SableDock SableHomeHeader SableHub SableLock SableFaceWatch SablePowerTwice SableAppLock SableSplat SableSetup)
    set(_path ${_sable_shell_dir}/qml/${_file}.qml)
    set_source_files_properties(${_path} PROPERTIES
        QT_RESOURCE_ALIAS qml/sable/${_file}.qml)
    list(APPEND QML_FILES ${_path})
endforeach()
set_source_files_properties(${_sable_shell_dir}/qml/SableLook.qml PROPERTIES
    QT_QML_SINGLETON_TYPE TRUE)
# The palette SableLook gives, the apps' own file.
set(_sable_palette ${_sable_shell_dir}/../apps/ui/Look.js)
set_source_files_properties(${_sable_palette} PROPERTIES
    QT_RESOURCE_ALIAS qml/sable/Look.js
    # A script in the module's qmldir makes the module's own import ambiguous.
    QT_QML_SKIP_QMLDIR_ENTRY TRUE)
list(APPEND QML_FILES ${_sable_palette})

# The design's icon weight; Marathon ships Thin and Bold.
set(_sable_font ${_sable_shell_dir}/fonts/Phosphor-Light.ttf)
set_source_files_properties(${_sable_font} PROPERTIES
    QT_RESOURCE_ALIAS qml/fonts/Phosphor-Light.ttf)
set(SABLE_UI_RESOURCES ${_sable_font})

# SableOS's controls in place of Silica's (sable/silica/sablesilica.h).
qt_add_resources(SABLE_SILICA_RCC ${_sable_shell_dir}/../silica/silica.qrc)
