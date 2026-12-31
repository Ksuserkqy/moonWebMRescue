// These whole-Cluster cuts apply only to the pinned Chrome example.
// tools/audio_gap_check.py finds the boundaries independently with ffprobe.
// Each Blob is immutable. Returning to the original sample loads fresh bytes.
function cutAudioSample(parts, mode) {
  const original = new Blob(parts);
  const ranges = mode === "mixed" ? [[48357, 49431]] :
    mode === "2" ? [[16676, 17026], [38893, 38923]] : [[16676, 17026]];
  const output = [];
  let start = 0;
  for (const [a, b] of ranges) {
    output.push(original.slice(start, a));
    start = b;
  }
  output.push(original.slice(start));
  return new Blob(output, {type:"video/webm"});
}

function prepareCuts(enabled) {
  if (!enabled) cut = "0";
  damagedSample = undefined;
  $("audioLab").hidden = !enabled;
  $("saveDamaged").hidden = true;
  $("cutResult").replaceChildren();
  if (!enabled) return;
  for (const choice of $("audioLab").querySelectorAll("[data-cut]")) {
    choice.setAttribute("aria-pressed", String(cut === choice.dataset.cut));
  }
}

function showCutResult() {
  if ($("audioLab").hidden) return;
  const info = $("cutResult");
  if (!damagedSample) {
    info.textContent = "切换丢包情景，或在下方模拟缺片。";
    return;
  }
  $("saveDamaged").hidden = false;
  const frames = report.segments.reduce((n, s) => n + s.frames, 0);
  const packets = report.segments.reduce((n, s) => n + s.audio.packets, 0);
  const removed = cut === "mixed" ? "移除 2 帧和 2 包" :
    cut === "2" ? "移除两处音频" : "移除 1.622 秒处的音频包";
  // The pinned source has 70 pictures and 70 Opus packets. The counts
  // to the left of each slash always come from the actual recovery report.
  info.replaceChildren(el("span", "", removed),
    el("strong", "", "保留 " + frames + "/70 帧 · " + packets + "/70 包"));
}
