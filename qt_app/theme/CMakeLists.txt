find_package(Qt6 REQUIRED COMPONENTS Svg)
add_library(ffmpegpp_theme STATIC theme.cpp icons.cpp motion.cpp)
set_source_files_properties(../../docs/public/images/app-icon.png PROPERTIES QT_RESOURCE_ALIAS app-icon.png)
qt_add_resources(ffmpegpp_theme ffmpegpp_theme_app_icon
    PREFIX "/ffmpegpp"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}"
    FILES
        ../../docs/public/images/app-icon.png
        tabler/LICENSE
        tabler/LICENSE-star-v3.36.0
        tabler/outline/star.svg
        tabler/filled/star.svg
        tabler/outline/logic-and.svg
        tabler/outline/logic-or.svg
        tabler/outline/logic-not.svg
        tabler/outline/logic-nand.svg
        tabler/outline/logic-nor.svg
        tabler/outline/logic-xor.svg
        tabler/outline/logic-xnor.svg
        tabler/outline/adjustments-horizontal.svg
        tabler/outline/building-store.svg
        tabler/outline/cards.svg
        tabler/outline/cloud-download.svg
        tabler/outline/database.svg
        tabler/outline/file-export.svg
        tabler/outline/file-import.svg
        tabler/outline/folder-open.svg
        tabler/outline/keyboard.svg
        tabler/outline/layout-grid.svg
        tabler/outline/layout-sidebar.svg
        tabler/outline/list-details.svg
        tabler/outline/playlist.svg
        tabler/outline/power.svg
        tabler/outline/puzzle.svg
        tabler/outline/robot.svg
        tabler/outline/search.svg
        tabler/outline/settings.svg
        tabler/outline/sitemap.svg
        tabler/outline/terminal.svg
)
target_include_directories(ffmpegpp_theme PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ffmpegpp_theme PUBLIC Qt6::Widgets Qt6::Gui PRIVATE Qt6::Svg)
target_compile_features(ffmpegpp_theme PUBLIC cxx_std_20)

if(BUILD_TESTING)
    add_executable(ffmpegpp_theme_test theme_test.cpp)
    target_link_libraries(ffmpegpp_theme_test PRIVATE ffmpegpp_theme Qt6::Test)
    ffmpegpp_add_test(theme monet_popups ffmpegpp_theme_test)
endif()
