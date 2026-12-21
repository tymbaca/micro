cmake_minimum_required(VERSION 3.16)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(testodin)

# Линкер выкидывает объектники из архива, если на символы никто не ссылается;
# app_main дергается из IDF неявно, поэтому просим оставить его.
target_link_options(${CMAKE_PROJECT_NAME}.elf PRIVATE "-Wl,--undefined=app_main")
