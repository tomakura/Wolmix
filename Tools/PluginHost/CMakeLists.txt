cmake_minimum_required(VERSION 3.22)
project(WolmixPluginHost LANGUAGES C CXX OBJCXX)
include(FetchContent)
set(JUCE_MODULES_ONLY ON CACHE BOOL "")
FetchContent_Declare(JUCE
    URL https://codeload.github.com/juce-framework/JUCE/tar.gz/refs/tags/7.0.12
    URL_HASH SHA256=94e3b35e1990cd67f59736bb5e1eff1cfd9590b16fea82696f309a8f59452434)
FetchContent_MakeAvailable(JUCE)
add_executable(WolmixPluginHost main.cpp)
target_compile_features(WolmixPluginHost PRIVATE cxx_std_17)
target_compile_definitions(WolmixPluginHost PRIVATE JUCE_PLUGINHOST_AU=1 JUCE_PLUGINHOST_VST3=1
    JUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1 JUCE_WEB_BROWSER=0 JUCE_USE_CURL=0 JUCE_MODAL_LOOPS_PERMITTED=1)
target_link_libraries(WolmixPluginHost PRIVATE juce::juce_audio_processors)
target_link_libraries(WolmixPluginHost PRIVATE "-framework CoreAudioKit")
