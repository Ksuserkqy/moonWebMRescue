# WebMRescue

[Try the demo](https://ksuserkqy.github.io/moonWebMRescue/) · [MoonBit example](../examples/trace/) · [中文](../README.md) · [MIT](../LICENSE)

When a browser recording is uploaded in numbered chunks, a missing upload can leave half a video frame at either edge of a gap. WebMRescue finds independently playable segments, retains original timestamps and exposes the source byte range of each encoded packet. It cannot reconstruct lost bytes.

## Try a failure case

Use recent Chrome. The demo starts with chunk 07 missing from a synthetic MediaRecorder capture. Click either segment to preview the exact exported bytes. The public site contains only the sailboat sample. Processing happens in a local worker.

Choose **备份补片** to check a simulated cache against the original SHA-256 manifest. One copy of chunk 07 has a single bit flipped. Only the fourth candidate is used and 98 frames become 110. Jump to 3.352 s, then choose **撤回补片** to undo. With your own trusted checksummed manifest, choose **选择备份** or repeat `--backup FILE` after `--manifest capture.json`. No file is written back.

Click the orange striped gap or **断点对照** to compare the last picture at 3.281 s with the restart at 4.188 s. Step inside each segment using its arrows. Save a still with **保存 PNG**. The skipped interval starts at 3.352 s. The difference between two retained timestamps alone cannot tell us how much time was lost.

Select **逐片对照** beside the timeline to rank all 16 single losses. Select **12** to jump to the first of 12 additional frames at 5.022 s. The default policy keeps 86 frames. Keeping complete blocks before the gap raises the count to 98. Click **验证解码** to decode each segment independently. The chart itself reports structural checks only.

[Two gaps](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9) yield three segments with 12, 24 and 38 frames. Use 下载 ZIP to save each recovered segment alongside the JSON report. Run 验证解码 first to include the browser’s per-segment decode checks. The report button opens a timestamp lookup. At 2000 ms there is no retained frame. At 3000 ms the most recent retained frame has a presentation timestamp of 2933 ms. Its compressed payload occupies bytes [6, 11766) of chunk 06. [Remove the first chunk](https://ksuserkqy.github.io/moonWebMRescue/#missing=0) to see why the tool refuses to export without a trusted header.

## Local use

Download the [latest release](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest). Open the file ending in `-offline.html` in Chrome, or extract `-cli.zip` and run `node webmrescue.js` from the extracted folder with Node.js 24. The CLI includes the five-second fixture. Use `SHA256SUMS.txt` to verify the two downloads.

[Open the delayed audio capture](https://ksuserkqy.github.io/moonWebMRescue/#late-audio) or select **晚到示例** in the offline HTML. Click **验证解码**. In this Chrome capture, ten pictures precede the first Opus packet. Jump to the first packet at 658 ms with **首包** or to the third at 775 ms with **预热结束**. The [waveform](late-audio.png) shows local decode peaks only after verification. All 70 pictures and 70 Opus packets keep their original timestamps. Run `moon run . -- --manifest examples/late-audio/capture.json` to locate the first audio payload at bytes [4775, 5734) in chunk 001.

[Remove one audio packet](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap) and click **断点对照**. The pictures read FRAME 23 and FRAME 24. Two independently playable segments retain all 70 pictures and 69 Opus packets. The 121 ms between packet timestamps includes the normal packet interval. Try [removing pictures too](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap=mixed) to see the count drop to 68. Click **下载受损样例** to download the actual input and run `node webmrescue.js --input audio-gap-mixed.webm --json` with the CLI release.

## Use the MoonBit libraries

Run `moon add Ksuserkqy/webmrescue@0.7.1` in your application. The [two-frame example](../MOONCAKES.md) recovers two VP8 segments from chunks 12 and 10, preserving the missing slot at 11. It runs on JavaScript, Native, Wasm and Wasm GC. The [registry package](https://mooncakes.io/docs/Ksuserkqy/webmrescue) also includes a standalone Opus packet inspector.

## Build from source

Install [MoonBit](https://www.moonbitlang.com/download/) with `moonc` 1.0.0-rc3 or newer and Node.js 24. Run the following from the project root.

```sh
moon test --deny-warn
moon run .
moon run . -- --trace-ms 3150 --json
moon run . -- --around-ms 2200 --json
moon run examples/trace --target wasm-gc
node tools/build-demo.mjs
```

The CLI uses a different five-second fixture. Chunk 002 is missing. The first cluster ID after the gap spans chunks 003 and 004. Expect two ten-frame segments with a missing interval of [2000, 3000) ms. Run `moon run . -- --trace-ms 2200` to see the gap and the observed byte ranges on either side. The source interval `[1:6375, 1:6725)` covers the final 350 bytes of chunk 001. Use `--json` for stable diagnostic codes. Open `_build/webmrescue.html` offline for the sailboat, audio and transparency demos.

To inspect your own file or numbered capture, keep it in the ignored `private/` directory. Export requires an explicit flag. Existing output files are never overwritten.

```sh
moon run . -- --input private/clip.webm --json
moon run . -- --manifest private/capture.json --export --out-dir private/out
moon run . -- --manifest private/capture.json --export --zip --out-dir private/bundle
```

If only numbered byte chunks remain, try `moon run . -- --chunks fixtures/chunks --range 0:4`. The folder picker also accepts `fixtures/chunks/`. Confirm 0 as the first number and enter 4 as the last number. Supply both original endpoints, including missing slots. At least two matching .bin or .part names must be present. Use the manifest if available.

Use `--export --zip` to write only `webmrescue.zip`, with one file per segment and the matching `webmrescue.json` report. The archive contains the video data and is unencrypted. Existing output files are never overwritten.

Start from the [manifest](../fixtures/capture.json). Keep every original sequence number. An empty or absent file marks a hole. The optional `--keep-prefix` policy accepts complete blocks before an interruption only in an anchored, unknown-size, video-only cluster. When you have the complete capture before transmission, `--print-checksummed-manifest` writes an optional SHA-256 manifest to stdout. Store it separately and use it as trusted input after transmission.

## Embed the library

Import `"Ksuserkqy/webmrescue/rescue"` in a package within this module. The [runnable client](../examples/trace/) demonstrates the [public API](../rescue/pkg.generated.mbti) without runtime file access. The recovery plan exposes a structured report, on-demand output, borrowed packet iterators and timestamp lookup. The [Opus inspector](../opus/pkg.generated.mbti) is independently reusable.

Supported inputs are millisecond WebM, one VP8 track, a restricted paired VP8 alpha layout or the tested Chrome VP8 + Opus layout with 60 ms packets. Every retained video block must request a displayed picture. Clusters with hidden reference pictures are skipped. The first two audio packets in each segment serve as decoder warm-up and may sound different. The current in-memory implementation accepts up to 256 MiB and 65,536 slots. VP9, AV1 and arbitrary Matroska layouts are outside this profile.

## Verify independently

```sh
python3 tools/verify.py
python3 tools/gap_matrix.py --full
```

For a check without media tools, run `python3 tools/verify.py --quick` with Python 3.10+ and a C compiler. CI runs it on Linux, macOS and Windows. It checks both debug and release builds on all four targets and verifies the missing slot, time window and frame source from the sample.

The full suite also requires Python 3.10+, a C compiler, FFmpeg with libvpx, ffprobe and libopus. CI runs the core on four MoonBit targets and exercises both HTML builds in offline Chrome. The optional second command checks all 65,536 subsets of the 16-chunk synthetic sample under two recovery policies.

A structurally valid packet can fail to decode. A decoded picture can still differ from the source. The offline browser reports its WebCodecs findings separately from structure and checksums. The reference suite checks original packet times and payloads with independent tools. See [measurements](measurements.md) for the trade-off between coverage and fidelity.
