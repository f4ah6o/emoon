PACKED_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
OUT ?= $(PACKED_DIR)/build

CC ?= cc
CXX ?= c++
AR ?= ar
CPPFLAGS ?=
CPPFLAGS += -D_GNU_SOURCE -D_FILE_OFFSET_BITS=64
CFLAGS ?= -std=c11 -O2 -Wall -Wextra -Wpedantic -fPIC -pthread
CXXFLAGS ?= -std=c++20 -O2 -Wall -Wextra -Wpedantic -fPIC -pthread
LDFLAGS ?=
LDLIBS ?= -lzstd -lcrypto -pthread

ASAN_FLAGS ?= -fsanitize=address,undefined -fno-omit-frame-pointer -g -O1

COMMON_CXX_OBJECTS := $(OUT)/pack_format.o $(OUT)/hash_util.o
PACKER_OBJECTS := $(OUT)/packer.o $(OUT)/pack_builder.o $(COMMON_CXX_OBJECTS)
UNPACK_OBJECTS := $(OUT)/emoon_unpack.o
TEST_RUNTIME_OBJECTS := $(OUT)/test_runtime.o $(UNPACK_OBJECTS)
TEST_HARNESS_OBJECTS := $(OUT)/test_pack_format.o $(COMMON_CXX_OBJECTS)

.PHONY: all unpack test-runtime test-c11 test-asan test clean

all: $(OUT)/emoon-pack $(OUT)/libemoon_unpack.a

# Pure C11 targets: buildable without a C++ compiler (e.g. CXX=/nonexistent/c++).
unpack: $(OUT)/libemoon_unpack.a

test-runtime: $(OUT)/test_runtime

$(OUT):
	mkdir -p $@

$(OUT)/%.o: $(PACKED_DIR)/%.c | $(OUT)
	$(CC) $(CPPFLAGS) $(CFLAGS) -MMD -MP -c $< -o $@

$(OUT)/%.o: $(PACKED_DIR)/%.cc | $(OUT)
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) -MMD -MP -c $< -o $@

$(OUT)/emoon-pack: $(PACKER_OBJECTS)
	$(CXX) $(LDFLAGS) -o $@ $^ $(LDLIBS)

$(OUT)/libemoon_unpack.a: $(UNPACK_OBJECTS)
	$(AR) rcs $@ $^

$(OUT)/test_runtime: $(TEST_RUNTIME_OBJECTS)
	$(CC) $(LDFLAGS) -o $@ $^ $(LDLIBS)

$(OUT)/test_unpack_c11: $(PACKED_DIR)/test_unpack_c11.c $(PACKED_DIR)/emoon_unpack.c $(PACKED_DIR)/emoon_unpack.h | $(OUT)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(LDFLAGS) $(PACKED_DIR)/test_unpack_c11.c -o $@ $(LDLIBS)

$(OUT)/test_pack_format: $(TEST_HARNESS_OBJECTS)
	$(CXX) $(LDFLAGS) -o $@ $^ $(LDLIBS)

test-c11: $(OUT)/test_unpack_c11
	$(OUT)/test_unpack_c11

test: $(OUT)/emoon-pack $(OUT)/test_runtime $(OUT)/test_pack_format $(OUT)/test_unpack_c11
	$(OUT)/test_unpack_c11
	$(OUT)/test_pack_format $(OUT)

test-asan: $(OUT)/emoon-pack $(OUT)/test_pack_format | $(OUT)
	mkdir -p $(OUT)/asan
	$(CC) $(CPPFLAGS) -std=c11 -Wall -Wextra -Wpedantic $(ASAN_FLAGS) -pthread \
		$(PACKED_DIR)/test_unpack_c11.c -o $(OUT)/asan/test_unpack_c11 $(LDLIBS)
	$(OUT)/asan/test_unpack_c11
	$(CC) $(CPPFLAGS) -std=c11 -Wall -Wextra -Wpedantic -fPIC $(ASAN_FLAGS) -pthread \
		-c $(PACKED_DIR)/emoon_unpack.c -o $(OUT)/asan/emoon_unpack.o
	$(CC) $(CPPFLAGS) -std=c11 -Wall -Wextra -Wpedantic -fPIC $(ASAN_FLAGS) -pthread \
		-c $(PACKED_DIR)/test_runtime.c -o $(OUT)/asan/test_runtime.o
	$(CC) $(ASAN_FLAGS) -pthread $(OUT)/asan/test_runtime.o $(OUT)/asan/emoon_unpack.o \
		-o $(OUT)/asan/test_runtime $(LDLIBS)
	cp $(OUT)/emoon-pack $(OUT)/asan/emoon-pack
	ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=1 \
		$(OUT)/test_pack_format $(OUT)/asan

clean:
	rm -f $(OUT)/*.o $(OUT)/*.d $(OUT)/emoon-pack $(OUT)/libemoon_unpack.a \
		$(OUT)/test_runtime $(OUT)/test_pack_format $(OUT)/test_unpack_c11
	rm -rf $(OUT)/test-work $(OUT)/asan

-include $(wildcard $(OUT)/*.d)
