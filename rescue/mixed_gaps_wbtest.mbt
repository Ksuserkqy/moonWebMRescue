///|
/// An Opus-only Cluster belongs between every pair of keyframe groups.
/// Losing that Cluster before chunking leaves no hole in the sequence.
/// Losing its numbered slot after chunking leaves the same available
/// media, but different evidence in the recovery report.
priv enum Bridge {
  Intact
  LostPacket
  LostChunk
}

///|
fn check_bridges(bridges : Array[Bridge], split : Int32) -> Unit raise {
  let chunks = [av_header(), startup_cluster(0, av_blocks())]
  let missing = []
  let starts = [0]
  let mut expected_packets = 3
  for i, bridge in bridges {
    let ms = (i + 1) * 240
    match bridge {
      Intact => {
        chunks.push(startup_cluster(ms - 60, sound(0)))
        expected_packets += 1
      }
      LostChunk => {
        missing.push(chunks.length())
        chunks.push(b"")
        starts.push(ms)
      }
      LostPacket => starts.push(ms)
    }
    let group = startup_cluster(ms, av_blocks())
    chunks.push(group[:split].to_owned())
    chunks.push(group[split:].to_owned())
    expected_packets += 3
  }

  // Feed the same bytes in reverse arrival order, omitting missing files.
  let incoming = []
  for k in 0..<chunks.length() {
    let i = chunks.length() - 1 - k
    if !chunks[i].is_empty() {
      incoming.push((i, chunks[i]))
    }
  }
  let plan = recover_numbered(incoming, first=0, last=chunks.length() - 1).unwrap()
  let r = plan.report
  assert_true(r.error is None)
  assert_true(r.missing == missing)
  assert_eq(r.segments.length(), starts.length())
  assert_eq(r.gaps.length(), starts.length() - 1)
  let mut discontinuities = 0
  let mut holes = 0
  let mut packets = 0
  for index, s in r.segments {
    let start = starts[index]
    let end = starts.get(index + 1).unwrap_or((bridges.length() + 1) * 240)
    let groups = (end - start) / 240
    assert_eq(s.frames, groups * 2)
    assert_eq(s.start_ms, start + 10)
    assert_eq(s.last_ms, end - 110)
    let audio = s.audio.unwrap()
    assert_eq(audio.start_ms, start)
    assert_eq(audio.warmup_until_ms, start + 120)
    assert_eq(audio.last_ms, end - 120)
    assert_eq(audio.packets, groups * 4 - 1)
    packets += audio.packets

    // Media, including any split packet, must come from this run alone.
    let media = plan.output_parts(index).unwrap().media
    assert_true(media.equal_to_bytes(replay(chunks, s.source)))
    for p in plan.packets(index).unwrap() {
      assert_true(p.payload.equal_to_bytes(replay(chunks, p.source)))
      let a = p.media_offset
      assert_true(media[a:a + p.payload.length()] == p.payload)
    }
    let file = plan.output(index).unwrap()
    let standalone = recover([file])
    assert_true(standalone.report.gaps.is_empty())
    assert_true(standalone.output(0) == Some(file))
    if index == 0 {
      continue
    }

    let gap = r.gaps[index - 1]
    assert_true(gap.discarded.is_empty())
    assert_eq(gap.resume_ms, Some(start + 10))
    match bridges[start / 240 - 1] {
      Intact => fail("continuous audio must not split a segment")
      LostChunk => {
        assert_true(gap.discontinuity is None)
        assert_true(gap.missing == [missing[holes]])
        holes += 1
      }
      LostPacket => {
        assert_true(gap.missing.is_empty() && gap.start_ms is None)
        let d = gap.discontinuity.unwrap()
        assert_eq(d.before_ms, start - 120)
        assert_eq(d.after_ms, start)
        discontinuities += 1
      }
    }
    // The missing sound must not become a frame or a decode dependency.
    let w = plan.frame_window(start - 60)
    assert_true(w.exact is None)
    assert_eq(w.before.unwrap().pts_ms, start - 110)
    assert_eq(w.before.unwrap().segment_index, index - 1)
    assert_eq(w.after.unwrap().pts_ms, start + 10)
    assert_eq(w.after.unwrap().segment_index, index)
    let deps = plan.frame_packets(start + 130).unwrap().to_array()
    assert_true(deps.map(p => p.pts_ms) == [start + 10, start + 130])
    assert_true(deps[0].key && !deps[1].key)
  }
  assert_eq(packets, expected_packets)
  assert_eq(holes, missing.length())
  assert_eq(discontinuities + holes, r.gaps.length())
}

///|
test "numbered gaps and clock breaks retain separate evidence in any order" {
  let choices = [Intact, LostPacket, LostChunk]
  let group = startup_cluster(240, av_blocks())
  for a in choices {
    for b in choices {
      for c in choices {
        // Across the Cluster ID, inside the keyframe, inside the last frame.
        for split in [2, group.length() / 2, group.length() - 1] {
          check_bridges([a, b, c], split)
        }
      }
    }
  }
}

///|
/// A verified backup repairs the transport loss only. A later Opus gap
/// already present when the digests were made must still be visible.
test "repairing one rejected bridge cannot fill a gap inside a trusted file" {
  let a = "a".repeat(64)
  let b = "b".repeat(64)
  let c = "c".repeat(64)
  let wrong = "d".repeat(64)
  let manifest = backup_manifest([a, b, c])
  let first = av_header() + startup_cluster(0, av_blocks())
  let bridge = startup_cluster(180, sound(0))
  let decoy = startup_cluster(181, sound(0))
  let middle = startup_cluster(240, av_blocks())
  let last = startup_cluster(480, av_blocks())
  let slots = [first, decoy, middle + last]
  let observed = [a, wrong, c]
  let prior = manifest.recover(slots, observed=Some(observed)).unwrap()
  assert_eq(prior.report.segments.length(), 3)
  assert_true(prior.report.missing.is_empty())
  let gaps = prior.report.gaps
  assert_eq(gaps.length(), 2)
  assert_true(gaps[0].mismatched == [42])
  assert_true(gaps[0].discontinuity is None)
  let clock = gaps[1].discontinuity.unwrap()
  assert_eq(clock.before_ms, 360)
  assert_eq(clock.after_ms, 480)
  let (fixed, used) = manifest
    .recover_with_backups(slots, observed, [decoy, bridge], [wrong, b])
    .unwrap()
  assert_true(
    used.fills == [{ chunk: 42, candidate_index: 1, replaced: true, }],
  )
  assert_true(fixed.report.integrity.unwrap().mismatched.is_empty())
  assert_eq(fixed.report.gaps.length(), 1)
  assert_true(fixed.report.gaps[0] == gaps[1])
  assert_eq(fixed.report.segments.length(), 2)
  assert_true(fixed.output(0) == recover([first + bridge + middle]).output(0))
  assert_true(fixed.output(1) == prior.output(2))
  assert_eq(fixed.frame_at(490).unwrap().source.first_chunk, 43)
  assert_true(slots[1] == decoy && observed[1] == wrong)
}
