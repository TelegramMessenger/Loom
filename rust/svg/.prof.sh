export CARGO_TARGET_DIR=/cache/s65/target
(cd rust && cargo build --release --offline -q -p loom-svg --example compare 2>&1 | grep -E -A5 "^error" | head -20)
E=/cache/s65/target/release/examples/compare
cd /cache/s65/out
for s in $SCENES; do
valgrind --tool=callgrind --callgrind-out-file=/cache/s65/cg.$s $E time 3 pictures/${s}0.svg >/dev/null 2>&1
echo == $s; callgrind_annotate /cache/s65/cg.$s 2>/dev/null | grep -E "PROGRAM|\?\?\?|libc" | head -${N:-22} | sed -E 's/\[[^]]*\]$//; s/\?\?\?://' | cut -c1-170
done
