PACKED_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
OUT ?= $(PACKED_DIR)/build

CXX ?= c++
AR ?= ar
CPPFLAGS ?=
CPPFLAGS += -D_GNU_SOURCE -D_FILE_OFFSET_BITS=64
CXXFLAGS ?= -std=c++20 -O2 -Wall -Wextra -Wpedantic -fPIC -pthread
LDFLAGS ?=
LDLIBS ?= -lzstd -lcrypto -pthread

COMMON_OBJECTS := $(OUT)/pack_format.o $(OUT)/hash_util.o
PACKER_OBJECTS := $(OUT)/packer.o $(OUT)/pack_builder.o $(COMMON_OBJECTS)
UNPACK_OBJECTS := $(OUT)/emoon_unpack.o $(COMMON_OBJECTS)
TEST_RUNTIME_OBJECTS := $(OUT)/test_runtime.o $(UNPACK_OBJECTS)
TEST_HARNESS_OBJECTS := $(OUT)/test_pack_format.o $(COMMON_OBJECTS)

.PHONY: all test clean

all: $(OUT)/emoon-pack $(OUT)/libemoon_unpack.a

$(OUT):
	mkdir -p $@

$(OUT)/%.o: $(PACKED_DIR)/%.cc | $(OUT)
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) -MMD -MP -c $< -o $@

$(OUT)/emoon-pack: $(PACKER_OBJECTS)
	$(CXX) $(LDFLAGS) -o $@ $^ $(LDLIBS)

$(OUT)/libemoon_unpack.a: $(UNPACK_OBJECTS)
	$(AR) rcs $@ $^

$(OUT)/test_runtime: $(TEST_RUNTIME_OBJECTS)
	$(CXX) $(LDFLAGS) -o $@ $^ $(LDLIBS)

$(OUT)/test_pack_format: $(TEST_HARNESS_OBJECTS)
	$(CXX) $(LDFLAGS) -o $@ $^ $(LDLIBS)

test: $(OUT)/emoon-pack $(OUT)/test_runtime $(OUT)/test_pack_format
	$(OUT)/test_pack_format $(OUT)

clean:
	rm -f $(OUT)/*.o $(OUT)/*.d $(OUT)/emoon-pack $(OUT)/libemoon_unpack.a \
		$(OUT)/test_runtime $(OUT)/test_pack_format
	rm -rf $(OUT)/test-work

-include $(wildcard $(OUT)/*.d)
