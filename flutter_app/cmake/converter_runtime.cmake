# Native desktop product runtime, shared by Linux and Windows Flutter bundles.
get_filename_component(CONVERTER_RUST_ROOT "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
find_program(CONVERTER_CARGO_EXECUTABLE cargo)
if(NOT CONVERTER_CARGO_EXECUTABLE)
  message(FATAL_ERROR "Cargo is required to build the embedded Piper runtime")
endif()
set(CONVERTER_CARGO_TARGET_DIR "${CONVERTER_RUST_ROOT}/target/flutter-${CMAKE_SYSTEM_NAME}-${CMAKE_SYSTEM_PROCESSOR}"
  CACHE PATH "Isolated native desktop Cargo output")
set(CONVERTER_RUNTIME_STAGE "${CMAKE_BINARY_DIR}/converter-runtime")
if(WIN32)
  set(CONVERTER_FFI_FILENAME "converter_ffi.dll")
else()
  set(CONVERTER_FFI_FILENAME "libconverter_ffi.so")
endif()
set(CONVERTER_FFI_LIBRARY "${CONVERTER_RUNTIME_STAGE}/lib/${CONVERTER_FFI_FILENAME}")
set(_converter_rustflags "$ENV{RUSTFLAGS}")
set(_converter_ort_dynamic 0)
if(DEFINED ENV{ORT_PREFER_DYNAMIC_LINK})
  set(_converter_ort_dynamic "$ENV{ORT_PREFER_DYNAMIC_LINK}")
  if(NOT _converter_ort_dynamic MATCHES "^[01]$")
    message(FATAL_ERROR "ORT_PREFER_DYNAMIC_LINK must be 0 or 1 for desktop packaging")
  endif()
endif()
if(NOT WIN32)
  string(APPEND _converter_rustflags " -C link-arg=-Wl,-rpath,$ORIGIN")
endif()
# scripts/build_flutter_desktop.rb passes NativeJob's host default (three on a
# local Linux host, one on hosted Linux runners and on Windows). A direct CMake
# run without it, or with an invalid value, stays serial.
set(_converter_build_jobs 1)
if("$ENV{CONVERTER_RUNTIME_BUILD_JOBS}" MATCHES "^[1-9][0-9]*$")
  set(_converter_build_jobs "$ENV{CONVERTER_RUNTIME_BUILD_JOBS}")
endif()
# scripts/build_flutter_desktop.rb sets CONVERTER_RUNTIME_PREBUILT=1 only after
# scripts/ffi_prebuilt.rb installed and verified the CI-built library with this
# source's content key (and the eSpeak data) under CONVERTER_CARGO_TARGET_DIR.
# Staging below still checks both. Without it Cargo builds as before.
if("$ENV{CONVERTER_RUNTIME_PREBUILT}" STREQUAL "1")
  set(_converter_cargo_step "${CMAKE_COMMAND}" -E echo "Using the verified prebuilt converter-ffi runtime")
else()
  set(_converter_cargo_step "${CMAKE_COMMAND}" -E env "CARGO_BUILD_JOBS=${_converter_build_jobs}" "CMAKE_BUILD_PARALLEL_LEVEL=${_converter_build_jobs}"
    "ORT_PREFER_DYNAMIC_LINK=${_converter_ort_dynamic}" ESPEAK_BUILD_SHARED_LIBS=0 "RUSTFLAGS=${_converter_rustflags}"
    "${CONVERTER_CARGO_EXECUTABLE}" build --locked --release -p converter-ffi
    --features piper-runtime --jobs "${_converter_build_jobs}"
    --manifest-path "${CONVERTER_RUST_ROOT}/Cargo.toml"
    --target-dir "${CONVERTER_CARGO_TARGET_DIR}")
endif()
add_custom_target(converter_ffi_runtime ALL
  COMMAND ${_converter_cargo_step}
  COMMAND "${CMAKE_COMMAND}"
    "-DCONVERTER_CARGO_TARGET_DIR=${CONVERTER_CARGO_TARGET_DIR}"
    "-DCONVERTER_RUNTIME_STAGE=${CONVERTER_RUNTIME_STAGE}"
    "-DCONVERTER_FFI_FILENAME=${CONVERTER_FFI_FILENAME}"
    -P "${CMAKE_CURRENT_LIST_DIR}/stage_converter_runtime.cmake"
  BYPRODUCTS "${CONVERTER_FFI_LIBRARY}"
    "${CONVERTER_RUNTIME_STAGE}/data/espeak-ng-data/phontab"
  WORKING_DIRECTORY "${CONVERTER_RUST_ROOT}"
  VERBATIM)
add_dependencies(${BINARY_NAME} converter_ffi_runtime)
