# Trace encoded frames without exporting a WebM

Run these commands from the module root with the MoonBit toolchain. The example uses only the public [rescue API](../../rescue/pkg.generated.mbti). It needs neither a browser nor FFmpeg.

```sh
moon run examples/trace
moon run examples/trace --target wasm-gc
moon test examples/trace --target native --deny-warn
```

[moon.pkg](moon.pkg) embeds exactly four public chunks at build time with `moon tool embed`. The resulting local `part*.mbt` files are ignored by Git. The example passes chunks 4, 1, 0 and 3 to `recover_numbered` in that order. The recorder's original bounds are 0 through 4 inclusive. The library places the four chunks by number and keeps a gap at 2. The test also compares every subset and arrival order with explicit slots, under both recovery policies.

```text
0 ms -> segment 1, PTS 0 ms, [0:435, 0:4253), 3818 bytes
2200 ms -> no retained frame
3000 ms -> segment 2, PTS 3000 ms, [4:15, 4:4193), 4178 bytes
3150 ms -> segment 2, PTS 3000 ms, [4:15, 4:4193), 4178 bytes
```

The Cluster starting the second segment straddles slots 3 and 4. Its first encoded picture occupies bytes 15 through 4192 of slot 4. The offsets exclude WebM metadata. The [test](example_wbtest.mbt) reads each payload from the original parts and compares the bytes with the packet iterator.

`frame_at` returns the last video PTS no later than the query within a retained segment's first and last picture times. It returns `None` in gaps and beyond the last picture, where the exact ending time is unknown. The API uses zero-based segment indices. The example prints one-based numbers to match the CLI. A byte range describes provenance only. It cannot prove that the picture decodes successfully.
