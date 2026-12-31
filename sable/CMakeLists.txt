# SableOS Native's part of the CMake build. Registered from the root
# CMakeLists.txt by one hook line (sable/docs/HOOKS.md), so Marathon's CTest
# run also runs SableOS tests and its test-reachability lint can see them.

if(BUILD_TESTING)
    # Existing health tests are part of the root host CTest run.
    set(SABLEHEALTH_TESTS_IN_OS ON)
    add_subdirectory("${CMAKE_SOURCE_DIR}/apps/sablehealth" health)
    unset(SABLEHEALTH_TESTS_IN_OS)
    set(_sable_cargo_flags --locked)
    if(MARATHON_CARGO_OFFLINE)
        list(APPEND _sable_cargo_flags --offline)
    endif()
    add_test(NAME Sable_Crates
        COMMAND ${CMAKE_COMMAND} -E env "CARGO_TARGET_DIR=${CMAKE_BINARY_DIR}/sable-cargo"
                "${MARATHON_CARGO}" test --workspace ${_sable_cargo_flags}
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/crates")
    # The rules of Sable Games.
    add_test(NAME Sable_Games
        COMMAND ${CMAKE_COMMAND} -E env "CARGO_TARGET_DIR=${CMAKE_BINARY_DIR}/sable-games-cargo"
                "${MARATHON_CARGO}" test --workspace ${_sable_cargo_flags}
        WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}/apps/games/core")
endif()

# The shell's look and navigation. Needs Keel's Silica, as Marathon's QML
# suites do (tests/CMakeLists.txt, configured after this file).
if(BUILD_TESTING)
    find_path(SABLE_SILICA_QMLDIR Sailfish/Silica/qmldir
        PATHS ${KEEL_QML} $ENV{KEEL_QML} /usr/lib/qt6/qml /usr/lib64/qt6/qml NO_DEFAULT_PATH)
    if(SABLE_SILICA_QMLDIR)
        add_test(NAME Sable_ShellQml COMMAND sh ${CMAKE_CURRENT_SOURCE_DIR}/shell/tests/run.sh)
        set_tests_properties(Sable_ShellQml PROPERTIES ENVIRONMENT "KEEL_QML=${SABLE_SILICA_QMLDIR}")
        set(ENV{KEEL_QML} ${SABLE_SILICA_QMLDIR})
        add_subdirectory(silica/tests)
        # The controls the apps share, at the screen of every phone in devices/.
        add_test(NAME Sable_AppControls COMMAND sh ${CMAKE_CURRENT_SOURCE_DIR}/apps/tests/run.sh)
        set_tests_properties(Sable_AppControls PROPERTIES ENVIRONMENT "KEEL_QML=${SABLE_SILICA_QMLDIR}")
        # SableOS's own apps.
        foreach(_app compass contacts games printtogo reader reef spaces tasks vault weather)
            add_test(NAME Sable_App_${_app} COMMAND sh ${CMAKE_SOURCE_DIR}/apps/${_app}/tests/run.sh)
            set_tests_properties(Sable_App_${_app} PROPERTIES ENVIRONMENT "KEEL_QML=${SABLE_SILICA_QMLDIR}")
        endforeach()
    endif()
endif()
