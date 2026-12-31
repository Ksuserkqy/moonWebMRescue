# WebMRescue

Recover independently playable VP8 WebM segments from numbered recorder chunks. All parsing, segmentation, frame lookup and export run in MoonBit. The libraries never read files or upload data.

[中文指南](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md) · [Try a recording with two gaps](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9) · [CLI and offline demo](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest) · [MIT](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/LICENSE)

## Run a two-frame example

Install the [MoonBit toolchain](https://www.moonbitlang.com/download/) with `moonc` 1.0.0-rc3 or newer. Create a separate application and add the module.

```sh
moon new --user example --name playback playback
cd playback
moon add Ksuserkqy/webmrescue@0.8.0
```

Use the following contents for `cmd/main/moon.pkg`.

```moonbit
import {
  "Ksuserkqy/webmrescue/rescue",
  "moonbitlang/core/encoding/base64",
}

pkgtype(kind: "executable")
```

Replace `cmd/main/main.mbt` with this example. The recorder numbered chunks 10 through 12. Chunk 12 arrived first and 11 never arrived. The two strings contain synthetic blue and orange 16 × 16 VP8 keyframes made with FFmpeg and libvpx. Chunk 10 also contains the WebM initialization data.

```mbt
///|
fn main {
  let blue = try! @base64.decode(
    "GkXfo4dCgoR3ZWJtGFOAZ/8VSalmgBZUrmuXrpXXgQGDgQGGhVZfVlA44IawgRC6gRAfQ7Z1w+eCAACjvYEAAICwAgCdASoQABAAAEcIhYWImYSIAgICdaoD+AIM/fsA/v9NEv/8SqfxKp/Eqn/xKp/9GH8MP4Yf3hA=",
  )
  let orange = try! @base64.decode(
    "H0O2dcPnggPoo72BAACA8AIAnQEqEAAQAABHCIWFiJmEiAICAnWqA/gD+gINTbYA/vvo///pk1e2Gg//TJ3/68wELuHf+utA",
  )
  let plan = @rescue.recover_numbered(
    [(12, orange), (10, blue)],
    first=10,
    last=12,
  ).unwrap()
  for n in plan.report.missing {
    println("missing \{n}")
  }
  for i, part in plan.report.segments {
    println("segment \{i + 1} starts at \{part.start_ms} ms")
  }
  let window = plan.frame_window(500)
  if window.exact is None && window.before is Some(a) && window.after is Some(b) {
    println("neighbors at \{a.pts_ms} and \{b.pts_ms} ms")
    let packets = plan.frame_packets(b.pts_ms).unwrap()
    println("decode from \{packets.next().unwrap().pts_ms} ms")
  }
  let frame = plan.frame_at(1000).unwrap()
  println("frame comes from chunk \{frame.source.first_chunk}")
  let profile = @rescue.loss_profile([blue, b"", orange], base=10).unwrap()
  let trial = profile.trials[1]
  println("without chunk \{trial.chunk} keep \{trial.whole.frames} frame")
}
```

Run `moon run cmd/main --target wasm-gc`. You should see the following output.

```text
missing 11
segment 1 starts at 0 ms
segment 2 starts at 1000 ms
neighbors at 0 and 1000 ms
decode from 1000 ms
frame comes from chunk 12
without chunk 12 keep 1 frame
```

## Use your own bytes

- **Numbered input** — Pass the original inclusive bounds from the recorder to `@rescue.recover_numbered`. Missing and empty chunks create gaps. Handle `Err` for invalid bounds, duplicate numbers or numbers outside the range. In production, check `plan.report.error` before exporting and handle optional results without unwrapping.
- **Ordered input** — Use `@rescue.recover(slots, base=10)` and keep an empty `b""` slot for every missing number. Losing the first chunk stops export.
- **Simulate one more loss** — `loss_profile` tries each present slot in turn. Slot 11 stays empty throughout the example. Losing 12 leaves just the blue frame. Check each policy's `error` before using its frame count. See [limits and input checks](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/usage.md#逐片评估丢失影响).
- **Trusted checksums** — Use `@rescue.parse_manifest` and `manifest.recover`. Provide host-computed SHA-256 values for present chunks and empty strings for absent slots. A mismatch isolates the whole chunk.
- **Read the result** — `plan.frame_at(ms)` returns the nearest preceding retained frame within a segment. A query in a gap returns `None`. `plan.output(0)` materializes the first WebM as bytes. `plan.output_parts(0)` and `plan.packets(0)` borrow byte views.
- **Step through retained pictures** — Use `frame_window(ms)` for strict chronological neighbors and exact timestamp matches. Check the segment index before stepping. `frame_packets(pts_ms)` supplies the video packets from the latest keyframe to that exact frame, including paired alpha. It yields no audio and returns `None` between pictures or inside a gap.
- **Inspect Opus separately** — Import `"Ksuserkqy/webmrescue/opus"` to use `@opus.inspect_head` and `@opus.inspect_packet` on byte views.

The libraries support JavaScript, Native, Wasm and Wasm GC. Inputs are limited to 65,536 slots and 256 MiB. The recovery profile covers millisecond VP8 WebM, paired alpha and a [limited Chrome VP8 + Opus layout](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio.md). Structural checks alone cannot prove that all compressed payloads decode or match the original recording.

[Five-second example](https://github.com/Ksuserkqy/moonWebMRescue/tree/main/examples/trace) · [Recovery API](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/rescue/pkg.generated.mbti) · [Independent validation](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md)
