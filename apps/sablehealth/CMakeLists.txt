cmake_minimum_required(VERSION 3.21)
project(SableHealth VERSION 1.0.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
find_package(Qt6 6.4 REQUIRED COMPONENTS Core Gui Qml Quick QuickControls2 Test Network Concurrent DBus)
find_package(Threads REQUIRED)
# Keep obsolete Qt usage and ignored mandatory results out of app/test builds.
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  add_compile_options(-Werror=deprecated-declarations -Werror=unused-result)
endif()
# Native OS cross-toolchain provides the same Cargo wrapper used by Games.
if(MARATHON_CARGO)
  set(CARGO "${MARATHON_CARGO}")
else()
  find_program(CARGO cargo REQUIRED)
endif()

set(RUST_TARGET_DIR "${CMAKE_CURRENT_BINARY_DIR}/cargo")
set(RUST_LIB "${RUST_TARGET_DIR}/release/${CMAKE_STATIC_LIBRARY_PREFIX}sablehealth_core${CMAKE_STATIC_LIBRARY_SUFFIX}")
add_custom_command(OUTPUT "${RUST_LIB}"
  COMMAND "${CMAKE_COMMAND}" -E env "CARGO_TARGET_DIR=${RUST_TARGET_DIR}"
          "${CARGO}" build --locked --offline --release
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/core"
  DEPENDS core/src/analytics.rs core/src/lib.rs core/src/summary.rs core/src/provider.rs core/src/provenance.rs core/src/history.rs core/Cargo.toml core/Cargo.lock rust-toolchain.toml
  VERBATIM)
add_custom_target(sablehealth_rust DEPENDS "${RUST_LIB}")
add_library(sablehealth_core STATIC IMPORTED GLOBAL)
set_target_properties(sablehealth_core PROPERTIES IMPORTED_LOCATION "${RUST_LIB}")
add_dependencies(sablehealth_core sablehealth_rust)

qt_add_executable(sablehealth src/main.cpp)
set(QML_FILES qml/Main.qml qml/HealthApp.qml qml/ActionButton.qml qml/MetricCard.qml qml/HistoryChart.qml qml/OriginCard.qml qml/RangeChart.qml qml/HistoryScreen.qml qml/SleepGraph.qml qml/SleepScreen.qml)
foreach(QML_FILE IN LISTS QML_FILES)
  get_filename_component(QML_NAME "${QML_FILE}" NAME)
  set_source_files_properties("${QML_FILE}" PROPERTIES QT_RESOURCE_ALIAS "${QML_NAME}")
endforeach()
qt_add_qml_module(sablehealth
  URI Sable.Health
  VERSION 1.0
  RESOURCE_PREFIX /qt/qml
  OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/Sable/Health"
  QML_FILES ${QML_FILES}
  SOURCES src/HealthModel.h src/HealthModel.cpp src/Preferences.h src/Preferences.cpp src/HealthFormat.h src/HealthFormat.cpp src/HealthExplorer.cpp src/Core.h src/GoogleHealth.h src/GoogleHealth.cpp src/GoogleSources.cpp src/GoogleSources.h src/GoogleHistory.cpp src/GoogleHistory.h src/GoogleTransport.cpp src/GoogleTransport.h src/NativeAccount.h src/NativeAccount.cpp src/AccountPersistence.cpp src/CredentialStore.cpp src/CredentialStore.h)
target_include_directories(sablehealth PRIVATE src)
target_link_libraries(sablehealth PRIVATE
  Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::Network Qt6::Concurrent Qt6::DBus
  sablehealth_core Threads::Threads ${CMAKE_DL_LIBS})
add_dependencies(sablehealth sablehealth_rust)

option(SABLEHEALTH_COVERAGE "Instrument the C++ translation units for coverage" OFF)
if(SABLEHEALTH_COVERAGE)
  if(NOT CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
    message(FATAL_ERROR "C++ coverage requires GCC")
  endif()
  target_compile_options(sablehealth PRIVATE --coverage)
  target_link_options(sablehealth PRIVATE --coverage)
endif()

if(PROJECT_IS_TOP_LEVEL)
  include(CTest)
endif()
set(_health_tests OFF)
if(BUILD_TESTING AND (PROJECT_IS_TOP_LEVEL OR SABLEHEALTH_TESTS_IN_OS))
  set(_health_tests ON)
endif()
option(SABLEHEALTH_TARGET_UI_QA "Build separate test-only UI executable for native device preview" OFF)
if(_health_tests OR SABLEHEALTH_TARGET_UI_QA)
  qt_add_executable(sh6_ui_test tests/ui_test.cpp src/HealthModel.cpp src/HealthModel.h src/Preferences.h src/Preferences.cpp src/HealthFormat.h src/HealthFormat.cpp src/HealthExplorer.cpp
    src/GoogleHealth.cpp src/GoogleSources.cpp src/GoogleSources.h src/GoogleHistory.cpp src/GoogleHistory.h src/GoogleTransport.cpp src/GoogleTransport.h src/GoogleHealth.h src/NativeAccount.cpp src/NativeAccount.h src/AccountPersistence.cpp src/CredentialStore.cpp src/CredentialStore.h)
  target_include_directories(sh6_ui_test PRIVATE src)
  qt_add_resources(sh6_ui_test ui_qml PREFIX "/qt/qml/Sable/Health" FILES ${QML_FILES})
  target_link_libraries(sh6_ui_test PRIVATE Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick
    Qt6::QuickControls2 Qt6::Test Qt6::Network Qt6::Concurrent Qt6::DBus
    sablehealth_core Threads::Threads ${CMAKE_DL_LIBS})
  add_dependencies(sh6_ui_test sablehealth_rust)
  set_target_properties(sh6_ui_test PROPERTIES OUTPUT_NAME ui_test)
  if(SABLEHEALTH_COVERAGE)
    target_compile_options(sh6_ui_test PRIVATE --coverage)
    target_link_options(sh6_ui_test PRIVATE --coverage)
  endif()
  qt_add_executable(sh6_model_test tests/model_test.cpp src/HealthModel.cpp src/HealthModel.h src/Preferences.h src/Preferences.cpp src/HealthFormat.h src/HealthFormat.cpp src/HealthExplorer.cpp src/GoogleHealth.cpp src/GoogleSources.cpp src/GoogleSources.h src/GoogleHistory.cpp src/GoogleHistory.h src/GoogleTransport.cpp src/GoogleTransport.h src/GoogleHealth.h src/NativeAccount.cpp src/NativeAccount.h src/AccountPersistence.cpp src/CredentialStore.cpp src/CredentialStore.h)
  target_include_directories(sh6_model_test PRIVATE src)
  target_link_libraries(sh6_model_test PRIVATE Qt6::Core Qt6::Gui Qt6::Qml Qt6::Test Qt6::Network Qt6::Concurrent Qt6::DBus
    sablehealth_core Threads::Threads ${CMAKE_DL_LIBS})
  add_dependencies(sh6_model_test sablehealth_rust)
  set_target_properties(sh6_model_test PROPERTIES OUTPUT_NAME model_test)
  if(SABLEHEALTH_COVERAGE)
    target_compile_options(sh6_model_test PRIVATE --coverage)
    target_link_options(sh6_model_test PRIVATE --coverage)
  endif()

  qt_add_executable(sh6_google_health_test tests/google_health_test.cpp src/GoogleHealth.cpp src/GoogleSources.cpp src/GoogleSources.h src/GoogleHistory.cpp src/GoogleHistory.h src/GoogleTransport.cpp src/GoogleTransport.h src/GoogleHealth.h src/NativeAccount.cpp src/NativeAccount.h src/AccountPersistence.cpp src/CredentialStore.cpp src/CredentialStore.h)
  target_include_directories(sh6_google_health_test PRIVATE src)
  target_link_libraries(sh6_google_health_test PRIVATE Qt6::Core Qt6::Gui Qt6::Network Qt6::Test Qt6::Concurrent Qt6::DBus
    sablehealth_core Threads::Threads ${CMAKE_DL_LIBS})
  add_dependencies(sh6_google_health_test sablehealth_rust)
  set_target_properties(sh6_google_health_test PROPERTIES OUTPUT_NAME google_health_test)
  if(SABLEHEALTH_COVERAGE)
    target_compile_options(sh6_google_health_test PRIVATE --coverage)
    target_link_options(sh6_google_health_test PRIVATE --coverage)
  endif()

  qt_add_executable(sh6_history_test tests/history_test.cpp src/Preferences.cpp src/Preferences.h
    src/GoogleHealth.cpp src/GoogleHealth.h src/GoogleHistory.cpp src/GoogleHistory.h
    src/GoogleSources.cpp src/GoogleSources.h src/GoogleTransport.cpp src/GoogleTransport.h src/NativeAccount.cpp src/NativeAccount.h src/AccountPersistence.cpp src/CredentialStore.cpp src/CredentialStore.h)
  target_include_directories(sh6_history_test PRIVATE src)
  target_link_libraries(sh6_history_test PRIVATE Qt6::Core Qt6::Gui Qt6::Network Qt6::Test Qt6::Concurrent Qt6::DBus sablehealth_core Threads::Threads ${CMAKE_DL_LIBS})
  add_dependencies(sh6_history_test sablehealth_rust)
  set_target_properties(sh6_history_test PROPERTIES OUTPUT_NAME history_test)
  if(SABLEHEALTH_COVERAGE)
    target_compile_options(sh6_history_test PRIVATE --coverage)
    target_link_options(sh6_history_test PRIVATE --coverage)
  endif()

  qt_add_executable(sh6_native_account_test tests/native_account_test.cpp src/NativeAccount.cpp src/NativeAccount.h src/AccountPersistence.cpp src/CredentialStore.cpp src/CredentialStore.h src/GoogleHealth.cpp src/GoogleSources.cpp src/GoogleSources.h src/GoogleHistory.cpp src/GoogleHistory.h src/GoogleTransport.cpp src/GoogleTransport.h src/GoogleHealth.h)
  target_include_directories(sh6_native_account_test PRIVATE src)
  target_link_libraries(sh6_native_account_test PRIVATE Qt6::Core Qt6::Gui Qt6::Network Qt6::Test Qt6::Concurrent Qt6::DBus sablehealth_core Threads::Threads ${CMAKE_DL_LIBS})
  add_dependencies(sh6_native_account_test sablehealth_rust)
  set_target_properties(sh6_native_account_test PROPERTIES OUTPUT_NAME native_account_test)
  if(SABLEHEALTH_COVERAGE)
    target_compile_options(sh6_native_account_test PRIVATE --coverage)
    target_link_options(sh6_native_account_test PRIVATE --coverage)
  endif()
  qt_add_executable(sh6_credential_store_test tests/credential_store_test.cpp src/CredentialStore.cpp src/CredentialStore.h)
  target_include_directories(sh6_credential_store_test PRIVATE src)
  target_link_libraries(sh6_credential_store_test PRIVATE Qt6::Core Qt6::DBus Qt6::Test)
  set_target_properties(sh6_credential_store_test PROPERTIES OUTPUT_NAME credential_store_test)
  if(SABLEHEALTH_COVERAGE)
    target_compile_options(sh6_credential_store_test PRIVATE --coverage)
    target_link_options(sh6_credential_store_test PRIVATE --coverage)
  endif()
endif()
if(_health_tests)
  find_package(Python3 3.11 REQUIRED COMPONENTS Interpreter)
  find_program(DBUS_RUN_SESSION dbus-run-session REQUIRED)
  add_test(NAME Sable_Health_Rust
    COMMAND "${CMAKE_COMMAND}" -E env "CARGO_TARGET_DIR=${CMAKE_CURRENT_BINARY_DIR}/cargo-tests"
            "${CARGO}" test --workspace --locked --offline
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/core")
  foreach(case test_authorize_google.py test_contract.py test_docker_build.py test_provision_google_client.py test_quality_gate.py)
    add_test(NAME Sable_Health_${case} COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_SOURCE_DIR}/tests/${case}")
    set_tests_properties(Sable_Health_${case} PROPERTIES ENVIRONMENT "PYTHONPATH=${CMAKE_CURRENT_SOURCE_DIR}")
  endforeach()
  add_test(NAME model_test COMMAND sh6_model_test)
  add_test(NAME google_health_test COMMAND sh6_google_health_test)
  add_test(NAME history_test COMMAND sh6_history_test)
  add_test(NAME native_account_test COMMAND sh6_native_account_test)
  add_test(NAME credential_store_test COMMAND ${DBUS_RUN_SESSION} -- $<TARGET_FILE:sh6_credential_store_test>)
  add_test(NAME ui_test COMMAND sh6_ui_test)
  set_tests_properties(ui_test PROPERTIES
    ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;SABLEHEALTH_UI_EVIDENCE=${CMAKE_CURRENT_BINARY_DIR}/ui-evidence"
    TIMEOUT 240)

  add_test(NAME cli_boundaries COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_cli.py" "$<TARGET_FILE:sablehealth>")
  set_tests_properties(cli_boundaries PROPERTIES
    ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software" TIMEOUT 45)

  foreach(VIEWPORT 411x411 549x549 432x960)
    add_test(NAME qml_smoke_${VIEWPORT} COMMAND sablehealth --smoke-test --size ${VIEWPORT})
    set_tests_properties(qml_smoke_${VIEWPORT} PROPERTIES
      ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software" TIMEOUT 20)
  endforeach()
endif()

# A desktop application, not a Marathon QML runner module.
install(TARGETS sablehealth RUNTIME DESTINATION bin)
install(FILES sablehealth.desktop DESTINATION share/applications)
install(FILES assets/icon.svg DESTINATION share/icons/hicolor/scalable/apps RENAME sablehealth.svg)
install(FILES LICENSE DESTINATION share/licenses/sablehealth)
