cmake_minimum_required(VERSION 3.20)
project(emoon_node_shim LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(EMOON_LIBNODE_DIR "" CACHE PATH "Path to prebuilt static libnode directory (include/ and lib/)")

set(_EMOON_SHIM_SRC "${CMAKE_CURRENT_SOURCE_DIR}/src/emoon_node_shim.cpp")
if(EMOON_LIBNODE_DIR AND EXISTS "${EMOON_LIBNODE_DIR}/include/node/node_version.h")
  file(READ "${EMOON_LIBNODE_DIR}/include/node/node_version.h" _NODE_VER_H)
  string(REGEX MATCH "#define[ \t]+NODE_MAJOR_VERSION[ \t]+([0-9]+)" _NODE_MAJOR_MATCH "${_NODE_VER_H}")
  if(CMAKE_MATCH_1 AND CMAKE_MATCH_1 GREATER_EQUAL 26)
    message(STATUS "Adapting emoon_node_shim.cpp for Node.js v${CMAKE_MATCH_1} (V8 15+ removed Context/Promise::GetIsolate)")
    file(READ "${_EMOON_SHIM_SRC}" _SHIM_CONTENT)
    string(REPLACE "promise->GetIsolate()" "v8::Isolate::GetCurrent()" _SHIM_CONTENT "${_SHIM_CONTENT}")
    string(REPLACE "ctx->GetIsolate()" "v8::Isolate::GetCurrent()" _SHIM_CONTENT "${_SHIM_CONTENT}")
    string(REPLACE "context->GetIsolate()" "v8::Isolate::GetCurrent()" _SHIM_CONTENT "${_SHIM_CONTENT}")
    set(_EMOON_SHIM_SRC "${CMAKE_CURRENT_BINARY_DIR}/emoon_node_shim_v26.cpp")
    file(WRITE "${_EMOON_SHIM_SRC}" "${_SHIM_CONTENT}")
  endif()
endif()

add_library(emoon_node_shim STATIC
  "${_EMOON_SHIM_SRC}"
)

target_include_directories(emoon_node_shim PUBLIC
  ${CMAKE_CURRENT_SOURCE_DIR}/include
)
target_include_directories(emoon_node_shim PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/src
)

if(EMOON_LIBNODE_DIR AND EXISTS "${EMOON_LIBNODE_DIR}/lib/libnode.a")
  if(EXISTS "${EMOON_LIBNODE_DIR}/nodecute-manifest.json")
    file(READ "${EMOON_LIBNODE_DIR}/nodecute-manifest.json" _NODECUTE_MANIFEST_JSON)
    string(JSON _NODECUTE_PROFILE ERROR_VARIABLE _NODECUTE_JSON_ERR GET "${_NODECUTE_MANIFEST_JSON}" "profile")
    if(NOT _NODECUTE_JSON_ERR AND _NODECUTE_PROFILE)
      message(STATUS "Linking nodecute selective static libnode (profile=${_NODECUTE_PROFILE}) from ${EMOON_LIBNODE_DIR}")
      target_compile_definitions(emoon_node_shim PUBLIC "EMOON_NODECUTE_PROFILE=\"${_NODECUTE_PROFILE}\"")
    else()
      message(STATUS "Linking static libnode from ${EMOON_LIBNODE_DIR}")
    endif()
  else()
    message(STATUS "Linking static libnode from ${EMOON_LIBNODE_DIR}")
  endif()
  target_compile_definitions(emoon_node_shim PUBLIC EMOON_HAS_LIBNODE=1)
  # The staged V8 serializer delegates do not export RTTI.
  if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
    target_compile_options(emoon_node_shim PRIVATE -fno-rtti)
  endif()
  target_include_directories(emoon_node_shim PRIVATE
    "${EMOON_LIBNODE_DIR}/include/node"
    "${EMOON_LIBNODE_DIR}/include"
  )
  file(GLOB LIBNODE_STATIC_LIBS "${EMOON_LIBNODE_DIR}/lib/*.a")
  string(JOIN " " LIBNODE_RSP_LIBS ${LIBNODE_STATIC_LIBS})
  file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/libnode.rsp" "-Wl,--start-group ${LIBNODE_RSP_LIBS} -Wl,--end-group\n")
  target_link_libraries(emoon_node_shim PUBLIC
    -Wl,--start-group
    ${LIBNODE_STATIC_LIBS}
    -Wl,--end-group
    pthread
    dl
    m
  )
else()
  message(STATUS "EMOON_LIBNODE_DIR not set or libnode.a missing; building ABI-compatible stub shim")
  file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/libnode.rsp" "\n")
  target_link_libraries(emoon_node_shim PUBLIC pthread)
endif()

add_executable(emoon_node_smoke
  src/smoke_main.cpp
)
target_link_libraries(emoon_node_smoke PRIVATE emoon_node_shim)
