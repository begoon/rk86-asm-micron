asm8080 := "bunx --bun --no-install asm8080"

default: verify test

install:
    bun install --frozen-lockfile

# build/asm-ed.bin, .rkr, .lst, .sym
build: install
    mkdir -p build
    {{asm8080}} src/asm-ed.asm -l -o build
    {{asm8080}} src/asm-ed.asm --format rkr --trailer-padding 2 -o build

# byte-for-byte comparison with the published program
verify: build
    cmp build/asm-ed.rkr original/ASM_ED.RKR
    @echo "identical to original/ASM_ED.RKR"

# behaviour, and the same with every routine moved
test: install
    bun test
