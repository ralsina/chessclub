.PHONY: all build test-c spec lint lint-fix clean

all: build test-c spec

build:
	shards build

test-c:
	mkdir -p bin
	sh ext/libchess/build.sh
	$(CXX) -std=c++20 -O2 ext/libchess/test.cpp ext/libchess/libchess.a -o bin/test-c
	bin/test-c

spec:
	crystal spec

bin/ameba: shard.lock
	shards build ameba

lint: bin/ameba
	./bin/ameba

lint-fix: bin/ameba
	./bin/ameba --fix

clean:
	rm -rf bin ext/cui/libcui.a ext/cui/libcui.o ext/cui/libcui.backend ext/libchess/*.o ext/libchess/libchess.a ext/libchess/libchess.stamp
