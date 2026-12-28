add_library(ffmpegpp_theme STATIC theme.cpp icons.cpp)
qt_add_resources(ffmpegpp_theme ffmpegpp_theme_app_icon
    PREFIX "/ffmpegpp"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../../docs/public/images"
    FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../docs/public/images/app-icon.png"
)
target_include_directories(ffmpegpp_theme PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ffmpegpp_theme PUBLIC Qt6::Widgets Qt6::Gui)
target_compile_features(ffmpegpp_theme PUBLIC cxx_std_20)

if(BUILD_TESTING)
    add_executable(ffmpegpp_theme_test theme_test.cpp)
    target_link_libraries(ffmpegpp_theme_test PRIVATE ffmpegpp_theme Qt6::Test)
    ffmpegpp_add_test(theme monet_popups ffmpegpp_theme_test)
endif()
