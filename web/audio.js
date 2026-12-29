// All positions use the recording clock. An absent packet and a decoded
// zero sample are different evidence, even when both produce no sound.
function onsetText({offset_ms: ms, leading_frames: count}) {
  if (ms === 0) return "首个音频包与首帧同时开始";
  if (ms < 0) return "首个音频包早 " + -ms + " ms";
  return "首个音频包晚 " + ms + " ms · 此前 " + count + " 帧";
}

function soundRange(s) {
  const start = Math.min(s.start_ms, s.audio.start_ms);
  return {start, duration: Math.max(s.last_ms, s.audio.last_ms + 60) - start};
}

function moveNeedle(s) {
  const {start, duration} = soundRange(s);
  const position = (video.currentTime * 1000 - start) / duration;
  $("audioNeedle").style.left = Math.min(1, Math.max(0, position)) * 100 + "%";
}

function renderSound() {
  const s = media(selection);
  const panel = $("audioDetail");
  panel.hidden = !currentUrl || !s?.onset;
  if (panel.hidden) return;
  const audio = s.audio;
  const peaks = envelopes[selection];
  $("audioTitle").textContent = "片段 " + two(selection + 1) + " 音轨";
  $("soundOffset").textContent = onsetText(s.onset);
  for (const [id, name, ms] of [["firstSound", "首包", audio.start_ms],
    ["warmSound", "预热结束", audio.warmup_until_ms]]) {
    const control = $(id);
    control.textContent = name + " " + time(ms);
    control.title = "暂停并定位到" + name;
    control.onclick = () => {
      video.pause();
      video.currentTime = ms / 1000;
    };
  }

  const {start, duration} = soundRange(s);
  $("waveRange").textContent = time(start) + " – " + time(start + duration);
  const canvas = $("wave");
  const {width, height} = canvas;
  const first = (audio.start_ms - start) / duration * width;
  const warm = (audio.warmup_until_ms - start) / duration * width;
  const g = canvas.getContext("2d");
  if (!g) {
    $("audioHint").textContent = "无法绘制音轨。前两个音频包用于解码预热。";
    return;
  }
  g.fillStyle = "#e4f3ed";
  g.fillRect(0, 0, width, height);
  if (first > 0) {
    g.save();
    g.beginPath();
    g.rect(0, 0, first, height);
    g.clip();
    g.fillStyle = "#f5f6f4";
    g.fillRect(0, 0, first, height);
    g.strokeStyle = "#cbd5d1";
    g.lineWidth = 2;
    g.beginPath();
    for (let x = 0; x < first + height; x += 18) {
      g.moveTo(x, 0);
      g.lineTo(x - height, height);
    }
    g.stroke();
    g.restore();
  }
  g.fillStyle = "#ffdfcb";
  g.fillRect(first, 0, warm - first, height);
  g.fillStyle = "#ad401a";
  g.fillRect(first, 0, 3, height);
  g.fillRect(warm, 0, 2, height);
  if (peaks) {
    // A bucket that straddles the onset must never paint the hatched lead.
    g.fillStyle = "#96bcb2";
    g.fillRect(first, height / 2 - 1, width - first, 2);
    g.fillStyle = "#086554";
    const w = width / peaks.length;
    peaks.forEach((peak, i) => {
      if (!peak) return;
      const h = Math.sqrt(peak / 255) * height;
      const x = Math.max(first, i * w);
      g.fillRect(x, (height - h) / 2, Math.max(0, (i + 1) * w - x), h);
    });
  }
  $("audioHint").textContent = (first > 0 ? "斜纹区没有音频包 · " : "") +
    "浅橙区为两包预热 · " + (peaks ? "深绿线为解码峰值" :
      verification ? "当前片段无可用峰值" : "点击「验证解码」查看峰值");
  moveNeedle(s);
}
