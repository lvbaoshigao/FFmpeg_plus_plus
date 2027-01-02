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
        tabler/filled/star.svg
        tabler/outline/adjustments-horizontal.svg
        tabler/outline/alert-triangle.svg
        tabler/outline/arrow-back-up.svg
        tabler/outline/arrow-forward-up.svg
        tabler/outline/building-store.svg
        tabler/outline/cards.svg
        tabler/outline/check.svg
        tabler/outline/chevron-left.svg
        tabler/outline/chevron-right.svg
        tabler/outline/clock.svg
        tabler/outline/cloud-download.svg
        tabler/outline/copy.svg
        tabler/outline/database.svg
        tabler/outline/device-floppy.svg
        tabler/outline/dots.svg
        tabler/outline/external-link.svg
        tabler/outline/file-export.svg
        tabler/outline/file-import.svg
        tabler/outline/file-text.svg
        tabler/outline/folder-open.svg
        tabler/outline/folder-plus.svg
        tabler/outline/grid-dots.svg
        tabler/outline/info-circle.svg
        tabler/outline/keyboard.svg
        tabler/outline/layers-intersect.svg
        tabler/outline/layout-grid.svg
        tabler/outline/layout-sidebar.svg
        tabler/outline/link.svg
        tabler/outline/list-details.svg
        tabler/outline/logic-and.svg
        tabler/outline/logic-nand.svg
        tabler/outline/logic-nor.svg
        tabler/outline/logic-not.svg
        tabler/outline/logic-or.svg
        tabler/outline/logic-xnor.svg
        tabler/outline/logic-xor.svg
        tabler/outline/maximize.svg
        tabler/outline/minus.svg
        tabler/outline/music.svg
        tabler/outline/photo.svg
        tabler/outline/player-pause.svg
        tabler/outline/player-play.svg
        tabler/outline/player-stop.svg
        tabler/outline/playlist.svg
        tabler/outline/plus.svg
        tabler/outline/power.svg
        tabler/outline/puzzle.svg
        tabler/outline/refresh.svg
        tabler/outline/robot.svg
        tabler/outline/search.svg
        tabler/outline/select-all.svg
        tabler/outline/settings.svg
        tabler/outline/sitemap.svg
        tabler/outline/star.svg
        tabler/outline/terminal.svg
        tabler/outline/trash.svg
        tabler/outline/upload.svg
        tabler/outline/video.svg
        tabler/outline/x.svg
)
target_include_directories(ffmpegpp_theme PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ffmpegpp_theme PUBLIC Qt6::Widgets Qt6::Gui PRIVATE Qt6::Svg)
target_compile_features(ffmpegpp_theme PUBLIC cxx_std_20)

if(BUILD_TESTING)
    add_executable(ffmpegpp_theme_test theme_test.cpp)
    target_link_libraries(ffmpegpp_theme_test PRIVATE ffmpegpp_theme Qt6::Test)
    ffmpegpp_add_test(theme monet_popups ffmpegpp_theme_test)
endif()
