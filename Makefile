.PHONY: build test check app bench clean

build:
	swift build

test:
	swift test

check:
	swift build
	swift test
	sh Scripts/check/check-localization.sh
	sh Scripts/check/run-csmc-tests.sh

app:
	sh Scripts/build/build-app.sh

bench:
	sh Scripts/bench/build-sampling-benchmark.sh Sources .build/sampling-benchmark full 24

clean:
	swift package clean
