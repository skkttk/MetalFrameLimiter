.PHONY: build test package install uninstall release clean

build:
	./scripts/build.sh

test: build
	./build/mfl_pacer_tests

package:
	./scripts/package-playcover.sh

release:
	./scripts/release-zip.sh

install:
	./scripts/install-playcover-genshin.sh

uninstall:
	./scripts/uninstall-playcover-genshin.sh

clean:
	rm -rf build dist release
