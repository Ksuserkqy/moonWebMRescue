"use strict";
const $ = id => document.getElementById(id);
const video = $("video");
const publicDemo = $("examples").dataset.edition === "pages";
$("offline").hidden = !publicDemo || location.protocol !== "https:";
const bytes = text => Uint8Array.from(atob(text), c => c.charCodeAt(0));
const two = value => String(value).padStart(2, "0");
const time = ms => ms == null ? "未知" :
  two(Math.floor(ms / 60000)) + ":" + two(Math.floor(ms / 1000) % 60) + "." +
  String(Math.floor(ms % 1000)).padStart(3, "0");
const filename = i => "recovered-" + (i + 1) + ".webm";
const media = i => report?.segments[i];
const clockRange = s => time(s.start_ms) + " – " + time(s.last_ms);
const spanText = s => "[" + s.first_chunk + ":" + s.first_offset + ", " +
  s.last_chunk + ":" + s.end_offset + ")";
const issues = {
  profile_needs_chunks: "逐片对照需要至少两个非空分片。",
  profile_limit: "逐片对照最多 64 个槽位，两种策略累计输入不能超过 512 MiB。仍可正常恢复分片。",
  profile_checksum_mismatch: "存在摘要不符的分片，请先核对来源。当前恢复仍隔离这些分片。",
  header_limit: "录制头的大小或元素数量超过限制。",
  scan_limit: "解析次数达到上限，已停止扫描。",
  report_limit: "扫描范围或异常位置过多，已停止分析。",
  output_limit: "输出段数或重复头部的总大小超过限制。",
  sha256_required: "请先打开附有可信 SHA-256 清单的分片目录。",
  backup_limit: "备份文件和原分片槽位合计最多 65,536 个。",
  invalid_sha256: "清单的 sha256 必须为每个原始分片提供一个 64 位十六进制摘要。",
  sha256_unavailable: "当前环境无法核对 SHA-256，请改用本机 Chrome 或命令行。",
  header_mismatch: "首片与清单摘要不符，无法信任录制头。",
  missing_manifest: "请选择根目录含 capture.json 的文件夹，或含至少两个同系列 .bin 或 .part 分片的目录。",
  manifest_present: "检测到清单文件，请确认文件名为 capture.json 并重新选择目录。",
  ambiguous_series: "分片有重名、编号冲突或多种命名方式。请用 capture.json 指定同一次录制的分片。",
  invalid_utf8: "capture.json 需要使用 UTF-8 编码。",
  invalid_manifest: "无法解析 capture.json，请检查字段和重复的键。",
  manifest_too_large: "capture.json 不得超过 64 KiB。",
  unsupported_mime: "清单的 mime 需要指定 VP8 WebM 视频。",
  invalid_directory: "未找到清单指定的分片子目录或其中没有文件。",
  ambiguous_directory: "目录里有重复路径，请核对分片名称。",
  invalid_path: "清单的 directory 或 pattern 无效，只能使用当前目录或直接子目录。",
  invalid_range: "分片编号范围无效，最多支持 65,536 个分片。",
  input_too_large: "原件与备份合计、补片后的输入均不能超过 256 MiB。",
  missing_header: "录制头随首片丢失，无法验证轨道。请恢复首片或选择其他编号。",
  invalid_ebml: "缺少有效 WebM 录制头。请选择从录制开头保存的文件。",
  unsupported_tracks: "需要单路 VP8 视频，可选受支持的 Chrome Opus 音轨。",
  invalid_info: "录制信息无效，或时间单位不是毫秒。",
  no_keyframe: "没有找到能从关键帧独立起播的完整视频簇。",
  truncated_live_cluster: "流式视频簇被截断",
  incomplete_tail: "丢弃末尾的残缺字节",
  truncated_cluster: "视频簇被截断",
  truncated_metadata: "索引或元数据被截断",
  invalid_metadata_size: "无法确认索引或元数据的长度",
  unconfirmed_end: "无法确认簇的结束位置",
  unframed_bytes: "有效起点之前的残余字节",
  invalid_opus: "Opus 包不完整或不符合支持的分帧格式",
  audio_discontinuity: "音频包时间不连续",
  av_skew: "两条轨道的时间间距过大",
  insufficient_av_warmup: "缺少足够的连续音视频用于起播",
  invalid_alpha_block: "透明度附加块校验失败",
  invalid_vp8: "VP8 帧头异常",
  unsupported_invisible: "含不显示的参考帧，已跳过整个视频簇",
  invalid_timestamp: "时间戳异常",
  invalid_track: "轨道号异常",
};
function el(tag, cls, text) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text != null) node.textContent = text;
  return node;
}
function icon(id) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("class", "icon");
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(svg.namespaceURI, "use");
  use.setAttribute("href", "#ico-" + id);
  svg.append(use);
  return svg;
}
function button(cls, title, action) {
  const b = el("button", cls);
  b.title = title;
  b.setAttribute("aria-label", title);
  b.onclick = action;
  return b;
}

let cut = "0", damagedSample;
let envelopes = [];
let worker, report, verification, selection = -1, omitted = [7], generation = 0, currentUrl;
let sample = true, folder = false, duration = 0, origin = 0, task = 0;
const pending = new Map();
const engineURL = URL.createObjectURL(new Blob([bytes($("engine").textContent)],
  { type: "text/javascript" }));

function startWorker() {
  worker?.terminate();
  for (const {reject} of pending.values()) reject(new Error("cancelled"));
  pending.clear();
  worker = new Worker(engineURL);
  worker.onmessage = ({data}) => {
    const request = pending.get(data.id);
    if (!request) return;
    if (data.progress) {
      if (request.generation === generation) {
        const {index, total} = data.progress;
        $("validation").textContent = "正在解码片段 " + (index + 1) + " / " + total;
      }
      return;
    }
    pending.delete(data.id);
    if (data.failed) request.reject(new Error("analysis"));
    else request.resolve(data);
  };
  worker.onerror = () => {
    for (const {reject} of pending.values()) reject(new Error("worker"));
    pending.clear();
    worker.terminate();
    worker = null;
  };
}
function request(action, details = {}) {
  return new Promise((resolve, reject) => {
    const id = ++task;
    pending.set(id, {resolve, reject, generation});
    try {
      worker.postMessage({id, action, ...details, keepPrefix: $("prefix").checked},
        details.chunks?.map(data => data.buffer) || []);
    } catch (error) {
      pending.delete(id);
      reject(error);
    }
  });
}
function notify(text) {
  $("notice").hidden = !text;
  $("notice").textContent = text;
}
function clearPlayer(message) {
  video.pause();
  video.removeAttribute("src");
  video.load();
  if (currentUrl) URL.revokeObjectURL(currentUrl);
  currentUrl = null;
  $("audioDetail").hidden = true;
  for (const id of ["playback", "seek", "advance", "fullscreen", "overlay", "sound"]) $(id).disabled = true;
  $("empty").hidden = !message;
  $("empty").textContent = message || "";
  $("overlay").hidden = true;
  $("seek").value = 0;
  $("clock").textContent = $("end").textContent = "--:--.---";
}
function saveFile(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = el("a");
  a.href = url;
  a.download = name;
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}
async function download(i, target) {
  const version = generation;
  target.disabled = true;
  try {
    const result = await request("output", {index: i});
    if (version === generation) saveFile(result.file, filename(i));
  } catch {
    if (version === generation) notify("无法生成下载文件，请重新打开录屏。");
  } finally { target.disabled = false; }
}
function drawSegment(s, i) {
  const row = el("div", "segment");
  const choose = button("choose", "预览片段 " + (i + 1), () => select(i, true));
  const caption = el("span");
  const title = el("span", "caption", "片段 " + two(i + 1));
  title.append(el("span", "count", s.frames + " 帧"));
  caption.append(title, el("span", "duration", clockRange(s)));
  choose.append(icon("play"), caption);
  const save = button("plain", "下载 " + filename(i), () => download(i, save));
  save.append(icon("download"));
  row.append(choose, save);
  $("segments").append(row);
}
function gapLabel(g) {
  if (g.discontinuity) {
    const {before_ms, after_ms} = g.discontinuity;
    return "音频包相隔 " + (after_ms - before_ms) + " ms";
  }
  const known = g.start_ms != null && g.resume_ms != null;
  const label = known ? ((g.resume_ms - g.start_ms) / 1000).toFixed(3) + " 秒" : "时长未知";
  const reasons = [];
  if (g.missing.length) reasons.push("缺少 " + g.missing.join("、") + " 号分片");
  if (g.mismatched.length) reasons.push(g.mismatched.join("、") + " 号摘要不符");
  const text = reasons.join("，") || "跳过损坏区间";
  return text + " · " + label;
}
function showGap(g, right) {
  const label = gapLabel(g);
  const node = report.segments.length ?
    button("gap", "断点对照 · " + label, () => inspectGap(g, right)) : el("div", "gap");
  node.append(icon("split"), el("span", "", label));
  if (report.segments.length) node.append(el("span", "edgeLink", "断点对照"));
  $("segments").append(node);
}
function timeline() {
  const track = $("timeline");
  const scale = $("scale");
  track.replaceChildren();
  scale.replaceChildren();
  if (!report.segments.length) {
    track.append(el("div", "loss", "无可用片段"));
    track.firstChild.style.width = "100%";
    return;
  }
  origin = Math.min(report.segments[0].start_ms, report.gaps[0]?.start_ms ?? Infinity);
  duration = Math.max(report.segments.at(-1).last_ms - origin, 1);
  const narrow = matchMedia("(max-width: 530px)").matches;
  const ticks = narrow ? (origin + duration >= 100000 ? 2 : 4) : 8;
  for (let n = 0; n <= ticks; n++) {
    const ms = origin + duration * n / ticks;
    const label = el("span", "", (ms / 1000).toFixed(duration < 10000 ? 2 : 1) + "s");
    label.style.left = n / ticks * 100 + "%";
    scale.append(label);
  }
  function add(node, width) {
    node.style.width = width / duration * 100 + "%";
    track.append(node);
  }
  const gaps = new Map(report.gaps.map(g => [g.resume_ms, g]));
  let cursor = origin;
  report.segments.forEach((s, i) => {
    const next = media(i + 1);
    const gap = next && gaps.get(next.start_ms);
    // A clock jump proves a decoder restart, not a lost-video duration.
    // Mark its exact restart instant, never a guessed span of missing video.
    const limit = !next ? origin + duration :
      gap && !gap.discontinuity ? (gap.start_ms ?? s.last_ms) : next.start_ms;
    const jump = gaps.get(s.start_ms);
    if (jump?.discontinuity) {
      const marker = button("clockBreak", "断点对照 · " + gapLabel(jump) + " · " +
        time(s.start_ms) + " 重新起播", () => inspectGap(jump, i));
      marker.style.left = (s.start_ms - origin) / duration * 100 + "%";
      track.append(marker);
    }
    if (cursor < s.start_ms) {
      const cut = gaps.get(s.start_ms);
      const lost = cut ? button("loss", "断点对照 · " + gapLabel(cut),
        () => inspectGap(cut, i)) : el("span", "loss");
      if ((s.start_ms - cursor) / duration > .14) lost.textContent = cut ? "对照" : "未知";
      add(lost, s.start_ms - cursor);
    }
    const bar = button("portion", "片段 " + (i + 1) + " · " + clockRange(s), () => select(i, true));
    if ((limit - s.start_ms) / duration > .1) bar.textContent = two(i + 1);
    add(bar, Math.max(0, limit - s.start_ms));
    cursor = limit;
  });
  const head = el("span");
  head.id = "playhead";
  track.append(head);
  updatePlayer();
}
function render() {
  const {video: track, segments, gaps} = report;
  const total = segments.reduce((sum, s) => sum + s.frames, 0);
  const codec = report.audio ? "VP8 + Opus" : "VP8";
  const metadata = track ? codec + "  ·  " + track.width + " × " + track.height : "WebM";
  $("skipKey").hidden = !gaps.some(g => !g.discontinuity);
  $("clockKey").hidden = !gaps.some(g => g.discontinuity);
  const firstJump = gaps.find(g => g.discontinuity);
  $("viewBreak").hidden = !firstJump;
  $("viewBreak").onclick = firstJump ? () =>
    inspectGap(firstJump, segments.findIndex(s => s.start_ms === firstJump.resume_ms)) : null;
  $("meta").textContent = (sample ? "Chrome MediaRecorder  ·  " : "") + metadata;
  $("summary").textContent = segments.length ?
    segments.length + " 个独立片段，共保留 " + total + " 帧" : "没有可导出的片段";
  const extra = segments.reduce((n, s) => n + s.clusters.reduce((sum, c) =>
    sum + (c.boundary === "prefix" ? c.frames : 0), 0), 0);
  $("benefit").textContent = report.keep_prefix ? (extra ? "多保留 " + extra + " 帧" : "无新增帧") : "";
  const dual = Boolean(report.audio) || (sample && ["av", "late"].includes($("examples").value));
  $("prefix").disabled = dual;
  $("prefixPolicy").hidden = dual;
  $("audioPolicy").hidden = !dual;
  $("viewer").classList.toggle("hasAudio", dual);
  $("sound").hidden = !dual;
  $("screen").classList.toggle("checker", segments.some(s => s.clusters.some(c => c.alpha)));
  if (dual && segments.length) {
    const packets = segments.reduce((sum, s) => sum + s.audio.packets, 0);
    $("benefit").textContent = packets + " 个音频包";
  }
  $("validation").replaceChildren(icon("info"), report.integrity ? "已核对摘要与结构" : "仅通过结构检查");
  $("verify").hidden = !segments.length;
  $("verify").disabled = false;
  $("verify").textContent = "验证解码";
  $("segments").classList.toggle("compact", segments.length > 2);
  $("segments").replaceChildren();
  $("segments").scrollTop = 0;
  const preceding = new Map(gaps.map(g => [g.resume_ms, g]));
  segments.forEach((s, i) => {
    if (preceding.has(s.start_ms)) showGap(preceding.get(s.start_ms), i);
    drawSegment(s, i);
  });
  if (preceding.has(undefined)) showGap(preceding.get(undefined), segments.length);
  if (report.error) {
    $("segments").append(el("p", "", issues[report.error] || "不支持的录制结构，请查看报告。"));
    $("validation").replaceChildren(icon("info"), "未生成任何文件");
  }
  timeline();
  $("report").disabled = false;
  archiveState();
  $("simulation").hidden = !sample || cut !== "0";
  $("sample").hidden = sample;
}
function markSelected() {
  document.querySelectorAll(".segment").forEach((node, i) => {
    node.classList.toggle("chosen", i === selection);
    if (i === selection) {
      const container = $("segments");
      const rect = node.getBoundingClientRect();
      const area = container.getBoundingClientRect();
      if (rect.top < area.top) container.scrollTop += rect.top - area.top - 5;
      else if (rect.bottom > area.bottom) container.scrollTop += rect.bottom - area.bottom + 5;
    }
    node.firstChild.setAttribute("aria-pressed", i === selection);
  });
  document.querySelectorAll(".portion").forEach((node, i) => {
    node.classList.toggle("active", i === selection);
  });
}
async function select(i, play) {
  const s = media(i);
  if (!s) return;
  if (i === selection && currentUrl) {
    if (play) togglePlayback();
    return;
  }
  const version = generation;
  selection = i;
  clearPlayer("正在准备预览…");
  markSelected();
  try {
    const result = await request("output", {index: i});
    if (generation !== version || selection !== i) return;
    currentUrl = URL.createObjectURL(result.file);
    $("seek").min = s.start_ms;
    $("seek").max = s.last_ms;
    $("end").textContent = time(s.last_ms);
    $("clock").textContent = time(s.start_ms);
    $("empty").hidden = true;
    $("overlay").hidden = false;
    for (const id of ["playback", "overlay", "fullscreen"]) $(id).disabled = false;
    $("advance").disabled = !media(i + 1);
    $("sound").disabled = !s.audio;
    video.src = currentUrl;
    renderSound();
    if (play) togglePlayback();
  } catch {
    if (version === generation) clearPlayer("无法生成该片段。请重新打开录屏。");
  }
}
function updatePlayer() {
  const s = media(selection);
  if (!s || !currentUrl) return;
  const ms = Math.min(s.last_ms, Math.max(s.start_ms, Math.round(video.currentTime * 1000)));
  if (s.audio) moveNeedle(s);
  $("clock").textContent = time(ms);
  $("seek").value = ms;
  $("seek").setAttribute("aria-valuetext", time(ms));
  if ($("playhead")) $("playhead").style.left = (ms - origin) / duration * 100 + "%";
}
async function togglePlayback() {
  if (!video.paused) return video.pause();
  try {
    await video.play();
  } catch (error) {
    if (error.name !== "AbortError") notify("浏览器未能播放此片段，请下载后独立验证。");
  }
}
function state() {
  const playing = !video.paused;
  document.querySelectorAll(".choose").forEach((node, i) => {
    const active = i === selection && playing;
    node.firstChild.replaceWith(icon(active ? "pause" : "play"));
    node.setAttribute("aria-label", (active ? "暂停片段 " : "预览片段 ") + (i + 1));
  });
  $("viewer").classList.toggle("playing", playing);
  for (const id of ["overlay", "playback"]) {
    $(id).replaceChildren(icon(playing ? "pause" : "play"));
    $(id).title = playing ? "暂停" : "播放";
    $(id).setAttribute("aria-label", $(id).title);
  }
}
video.onloadeddata = () => {
  if (!media(selection)) return;
  $("seek").disabled = media(selection).frames <= 1;
  updatePlayer();
};
video.ontimeupdate = updatePlayer;
video.onplay = video.onpause = video.onended = () => { state(); updatePlayer(); };
if ("requestVideoFrameCallback" in video) {
  video.requestVideoFrameCallback(function tick() {
    updatePlayer();
    video.requestVideoFrameCallback(tick);
  });
}
video.onerror = () => {
  if (currentUrl) clearPlayer("预览解码失败。可下载片段进行独立验证。");
};
function soundState() {
  const muted = video.muted;
  $("sound").replaceChildren(icon(muted ? "muted" : "volume"));
  $("sound").title = muted ? "开启声音" : "静音";
  $("sound").setAttribute("aria-label", $("sound").title);
}
$("sound").onclick = () => { video.muted = !video.muted; soundState(); };
video.onvolumechange = soundState;
$("overlay").onclick = $("playback").onclick = togglePlayback;
$("seek").oninput = () => { video.currentTime = Number($("seek").value) / 1000; };
$("advance").onclick = () => select(selection + 1, true);
$("fullscreen").onclick = async () => {
  if (document.fullscreenElement) await document.exitFullscreen();
  else if ($("viewer").requestFullscreen) await $("viewer").requestFullscreen();
  else video.webkitEnterFullscreen?.();
};

let displayedTrace;
function modal(title, save = false) {
  displayedTrace = undefined;
  $("save").disabled = false;
  $("dialogTitle").textContent = title;
  $("save").hidden = !save;
  $("details").replaceChildren();
  $("dialog").showModal();
  $("dialog").scrollTop = 0;
  return $("details");
}
$("dismiss").onclick = () => $("dialog").close();
$("guide").onclick = () => {
  const area = modal("如何复核恢复结果");
  for (const text of [
    "默认展示第 7 号分片丢失后的帆船录屏。选择其他编号可切换缺片位置，点击已选编号或「恢复全部」查看完整录制。",
    "点斜纹缺口或「断点对照」逐帧核对两侧的画面。每一侧都只在本段移动。PNG 保存当前解码画面，不含音频。",
    "点「备份补片」核对示例缓存。它含 03、00、07 号和一份损坏的 07 号副本。选择缺片或撤回可回到原样。",
    "本地补片需要传输前保存的可信 SHA-256 清单。打开分片文件夹后点「选择备份」，可一次选多个文件。只在内存中使用匹配内容。",
    "逐片对照从原始分片开始，两种策略各试一次。示例中点一行即可预览，本地目录只提供只读对照。",
    "勾选「多选」后可以同时移除多个分片，再点已缺编号可以还原该片。取消多选时只保留最后选中的缺片。",
    publicDemo ? "标题旁可切换帆船和音频晚到两个合成示例。" : "标题旁可切换双轨、晚到或透明示例。",
    "在晚到示例中切换丢包情景。下载受损样例再打开，可独立复测恢复结果。点「验证解码」查看峰值，点「首包」和「预热结束」定位画面。",
    "点击片段或时间线预览。显示的是第一帧和最后一帧的原始时间戳。缺片和结构损坏会隔开两个片段，起止证据不足时显示未知。",
    "「下载 ZIP」将每个独立片段和 JSON 报告保存在一个包里。先点「验证解码」可以把结果带进报告。ZIP 未加密，含实际录屏。",
    "「打开录屏」支持单个 WebM 文件或分片文件夹。有 capture.json 时按清单读取，否则需确认同一组 .bin 或 .part 分片的首尾编号。支持单路 VP8 或特定 Chrome VP8 + Opus 录制，合计最大 256 MiB。文件只在浏览器内存中处理，重新载入页面会丢弃当前结果。",
    "默认保留完整视频簇。勾选「保留断点前的完整帧」后，可额外保留从可靠关键帧开始、在断点前完整结束的流式视频块。切换到另一份录屏时恢复默认设置。",
    "「查看报告」可输入原始毫秒数，定位不晚于该时刻的最近一帧。仅限各段首末帧之间，缺口内不推测画面。查询后，下载的报告会包含本次定位。",
    "「验证解码」使用浏览器 WebCodecs，逐段核对视频、透明度和音频的解码数量与原始时间戳。验证时不播放声音。结果仅适用于当前输入，无法证明与丢失的原片完全一致。",
    "双轨录屏预览默认静音。每段开头两个音频包用于解码预热，声音可能与原录制有差异。透明录屏用方格衬底展示透明度。",
    "每段单独下载，保留原始视频簇。结构校验不能证明每一帧都能解码。请使用项目的 FFmpeg 对照命令独立复核。",
  ]) area.append(el("p", "", text));
};
$("licenses").onclick = () => {
  modal("开源许可").append(el("pre", "", $("licenseText").content.textContent));
};
const decodeReasons = {
  unsupported: "当前浏览器没有可用的解码器",
  limit: "超过浏览器验证的资源上限",
  timeout: "解码器未按时返回",
  decoder: "解码器拒绝数据",
  timestamp: "解码时间戳与输入时钟不符",
  clock_drift: "解码采样时钟与原始时间偏差超过 20 ms",
  audio_shape: "音频采样数、声道或采样率不符",
  frame_size: "解码图像尺寸不符",
  count: "解码输出数量不符",
  packet: "无法读取已验证的编码包",
};
$("verify").onclick = async () => {
  if (verification) return $("report").click();
  const version = generation;
  $("verify").disabled = true;
  archiveState();
  $("validation").textContent = "正在准备解码…";
  try {
    const result = await request("verify");
    if (version !== generation || !result.decode) return;
    verification = result.decode;
    envelopes = result.envelopes;
    renderSound();
    const status = verification.status;
    const n = verification.segments.filter(s => s.status === "passed").length;
    $("validation").dataset.state = status;
    const message = status === "passed" ? "全部 " + n + " 段解码通过" :
      verification.segments.every(s => s.reason === "unsupported") ? "浏览器不支持解码验证" :
        n + " / " + verification.segments.length + " 段通过";
    $("validation").replaceChildren(icon(status === "passed" ? "check" : "info"), message);
    document.querySelectorAll(".caption").forEach((caption, i) => {
      const s = verification.segments[i];
      const text = s.status === "passed" ? "通过" : s.status === "failed" ? "失败" : "未验证";
      caption.append(el("span", "proof " + s.status, text));
    });
    $("verify").textContent = "查看明细";
  } catch {
    if (version === generation) $("validation").textContent = "未完成解码验证，可重试";
  } finally {
    if (version === generation) {
      $("verify").disabled = false;
      archiveState();
    }
  }
};
function addTrace(area) {
  const form = el("form", "trace");
  const label = el("label", "", "原始时间（毫秒）");
  label.htmlFor = "traceMs";
  const input = el("input");
  input.id = "traceMs";
  input.inputMode = "numeric";
  input.autocomplete = "off";
  input.value = $("seek").value;
  const query = el("button", "quiet", "定位帧来源");
  query.type = "submit";
  const answer = el("div", "traceAnswer");
  answer.setAttribute("role", "status");
  const hint = "仅在片段首末帧之间查找不晚于该时间的最近一帧。";
  answer.textContent = hint;
  input.oninput = () => {
    displayedTrace = undefined;
    answer.textContent = hint;
  };
  form.onsubmit = async event => {
    event.preventDefault();
    if (query.disabled) return;
    const raw = input.value;
    const ms = Number(raw);
    if (!/^[0-9]{1,10}$/.test(raw) || ms > 2147483647) {
      answer.textContent = "请输入 0 到 2147483647 之间的整数毫秒数。";
      return;
    }
    const version = generation;
    query.disabled = $("save").disabled = true;
    $("dialog").scrollTop = 0;
    answer.textContent = "正在查找…";
    try {
      const {trace} = await request("trace", {index: ms});
      if (generation !== version || !form.isConnected || input.value !== raw) return;
      displayedTrace = trace;
      const {frame} = trace;
      if (!frame) {
        answer.textContent = time(ms) + " 不在任何片段的首末帧范围内。";
        return;
      }
      const type = frame.key ? "关键帧" : "预测帧";
      answer.replaceChildren(el("strong", "", "片段 " + two(frame.segment_index + 1) +
        " · " + time(frame.pts_ms) + " · " + type));
      for (const [name, span] of [["VP8", frame.source], ["Alpha", frame.alpha]]) {
        if (span) answer.append(el("div", "", name + " " + spanText(span) + " · " + span.bytes + "\u00a0字节"));
      }
    } catch {
      if (form.isConnected) answer.textContent = "无法定位，请重新打开录屏。";
    } finally {
      if (form.isConnected) query.disabled = $("save").disabled = false;
    }
  };
  form.append(label, input, query, answer);
  area.append(form);
}
$("report").onclick = () => {
  const area = modal("恢复报告", true);
  const limited = report.error?.endsWith("_limit");
  const intro = limited ? "已触发资源上限，所有待导出片段均已清空。" : report.header ? "头部来自 " + spanText(report.header) + "。偏移从 0 开始，右端不计入范围。" :
    "录制头不可用。";
  if (report.segments.length) addTrace(area);
  area.append(el("p", "", intro));
  area.append(el("p", "", report.keep_prefix ? "已启用断点前完整帧保留。标为「前缀」的行只包含断点前的完整块。" :
    "当前策略仅保留完整视频簇。"));
  if (report.integrity) {
    const {checked, mismatched} = report.integrity;
    area.append(el("p", "", "按清单核对 SHA-256，共 " + checked + " 个分片，" +
      (mismatched.length ? "已隔离摘要不符的分片 " + mismatched.join("、") : "全部匹配") + "。"));
  }
  if (backup) {
    area.append(el("strong", "", "备份补片 · " + backup.candidates + " 个文件中采用 " + backup.used + " 个"));
    for (const fill of backup.fills) {
      const why = fill.replaced ? "原件摘要不符" : "原件缺失";
      area.append(el("p", "", two(fill.chunk) + " 号来自第 " + (1 + fill.candidate_index) +
        " 个备份，" + why + "。"));
    }
    if (backup.unresolved.length) area.append(el("p", "", "仍未找回 " + backup.unresolved.join("、") + " 号。"));
  }
  if (report.error) area.append(el("p", "", "诊断代码 " + report.error));
  if (report.missing.length) area.append(el("p", "", "缺少分片 " + report.missing.join("、")));
  for (const g of report.gaps) {
    if (g.discontinuity) {
      const {before_ms, after_ms} = g.discontinuity;
      area.append(el("strong", "", gapLabel(g) + " · 从 " + time(g.resume_ms) + " 的关键帧重新起播"));
      area.append(el("p", "", "相邻保留包的时间为 " + time(before_ms) + " 和 " +
        time(after_ms) + "。仅凭包间隔无法确定丢失时长或数量。"));
    } else {
      area.append(el("strong", "", "跳过 " + time(g.start_ms) + " – " + time(g.resume_ms)));
    }
    for (const d of g.discarded) {
      area.append(el("p", "", spanText(d.source) + " · " + (issues[d.reason] || d.reason)));
    }
  }
  report.segments.forEach((s, i) => {
    area.append(el("strong", "", "片段 " + two(i+1) + " · " + s.frames + " 帧"));
    if (verification) {
      const check = verification.segments[i];
      const line = check.status === "passed" ?
        "解码通过，视频 " + check.video + " 帧" + (check.alpha ? "，透明度 " + check.alpha + " 帧" : "") +
        (check.audio ? "，音频 " + check.audio + " 包" : "") :
        (check.status === "failed" ? "解码失败，" : "未验证，") + decodeReasons[check.reason];
      area.append(el("p", "proof " + check.status, "WebCodecs · " + line));
      if (check.audio_clock) {
        const clock = check.audio_clock === "packet_pts" ? "原包时间" : "连续采样时钟";
        area.append(el("p", "", "解码音频使用" + clock + "，与原包时间最大相差 " +
          check.max_audio_delta_us / 1000 + " ms。" + (check.max_sample_error_us ?
            "采样时钟取整偏差最大 " + check.max_sample_error_us + " 微秒。" : "")));
      }
    }
    if (s.onset) {
      area.append(el("p", "", onsetText(s.onset) + "。首个 Opus 包载荷 " +
        spanText(s.onset.first_packet) + "，" + s.onset.first_packet.bytes + " 字节。"));
    }
    if (s.audio) {
      area.append(el("p", "", "Opus · " + s.audio.packets + " 包 · " + clockRange(s.audio) +
        "。前两包用于解码预热，第三包从 " + time(s.audio.warmup_until_ms) + " 开始。"));
    }
    const table = el("table");
    const tr = table.insertRow();
    for (const h of ["簇起点", s.audio ? "视频帧 / 音频包" : "帧数", "分片号与字节偏移"]) tr.append(el("th", "", h));
    for (const c of s.clusters) {
      const row = table.insertRow();
      const count = s.audio ? c.frames + " / " + c.audio_packets : c.frames;
      const title = row.insertCell();
      title.append(el("span", "", time(c.start_ms)));
      if (c.boundary === "prefix") title.append(" 前缀");
      for (const text of [count, spanText(c.source)]) row.insertCell().textContent = text;
    }
    area.append(table);
  });
  if (verification) area.append(el("p", "", "解码验证比较了帧数、时间戳和输出格式，无法证明内容与原片一致。"));
  else area.append(el("p", "", "尚未逐帧验证解码。"));
  area.append(el("p", "", "JSON 文件不包含文件名、分片摘要或视频载荷。"));
};
function reportJSON(exported) {
  const data = { schema_version: 1, validation: report.integrity ? "structure_and_checksums" : "structure_only",
    error: report.error || null, report, backup, exported, trace: displayedTrace, decode: verification || undefined };
  return JSON.stringify(data, null, 2);
}
$("save").onclick = () => {
  saveFile(new Blob([reportJSON(0)], {type:"application/json"}), "webmrescue.json");
};
let packing = false;
function archiveState() {
  const target = $("archive");
  target.disabled = !report?.segments.length || packing || $("verify").disabled;
  target.setAttribute("aria-busy", String(packing));
  $("archiveLabel").textContent = packing ? "打包中…" : "下载 ZIP";
}
$("archive").onclick = async () => {
  if (!report?.segments.length || $("archive").disabled) return;
  const version = generation;
  packing = true;
  archiveState();
  try {
    const {file} = await request("archive", {summary: reportJSON(report.segments.length)});
    if (version === generation) saveFile(file, "webmrescue.zip");
  } catch {
    if (version === generation) notify("打包失败，请分别下载各片段和报告。");
  } finally {
    if (version === generation) {
      packing = false;
      archiveState();
    }
  }
};
// Profiles are based on the original capture. Expanding the comparison
// must not change the active omissions, decoding evidence or exported bytes.
let impact, impactToken = 0;
function closeImpact() {
  ++impactToken;
  $("compare").setAttribute("aria-expanded", "false");
  $("impact").hidden = true;
}
function drawImpact() {
  const p = impact.loss_profile;
  const trials = p.trials.slice();
  const limited = result => result.error?.endsWith("_limit");
  const gain = t => limited(t.whole) || limited(t.prefix) ? -Infinity :
    t.prefix.frames - t.whole.frames;
  const sort = $("impactSort").value;
  if (sort === "gain") trials.sort((a, b) => gain(b) - gain(a));
  if (sort === "loss") trials.sort((a, b) =>
    (limited(a.whole) ? Infinity : a.whole.frames) - (limited(b.whole) ? Infinity : b.whole.frames));
  const max = Math.max(1, p.whole.frames, p.prefix.frames,
    ...trials.map(t => Math.max(t.whole.frames, t.prefix.frames)));
  const rows = $("impactRows");
  rows.replaceChildren();
  for (const t of trials) {
    const number = sample ? two(t.chunk) : String(t.chunk);
    const delta = gain(t);
    const reason = t.whole.error || t.prefix.error;
    const label = !Number.isFinite(delta) ? "超出上限" : reason === "missing_header" ?
      "首片缺失" : reason === "no_keyframe" ? "无起播帧" : reason ? "录制头不完整" : "";
    const count = result => limited(result) ? "—" : result.frames;
    const title = "缺 " + number + " 号，完整簇 " + t.whole.frames + " 帧，含前缀 " +
      t.prefix.frames + " 帧" + (label ? "，" + label : "");
    const row = sample ? button("impactRow", title + "，预览" +
      (delta > 0 ? "含前缀结果" : "完整簇结果"), () => {
      $("multi").checked = false;
      $("prefix").checked = delta > 0;
      analyze([t.chunk], undefined, false, delta > 0);
      $("slots").children[t.chunk].focus({preventScroll:true});
      $("viewer").scrollIntoView({block:"start"});
    }) : el("div", "impactRow");
    row.dataset.chunk = t.chunk;
    if (!sample) {
      row.setAttribute("role", "group");
      row.setAttribute("aria-label", Number.isFinite(delta) ? title : "缺 " + number + " 号，超出处理上限");
    }
    const bar = el("span", "impactBar");
    bar.setAttribute("aria-hidden", "true");
    const whole = el("i"), extra = el("i");
    whole.style.width = (100 * t.whole.frames / max) + "%";
    extra.style.width = (100 * Math.max(0, delta) / max) + "%";
    bar.append(whole, extra);
    if (label) bar.title = label;
    if (label && (!Number.isFinite(delta) || (!t.whole.frames && !t.prefix.frames))) {
      bar.replaceChildren(el("span", "", label));
    }
    row.append(el("span", "", number), bar, el("span", "", count(t.whole)),
      el("span", "", count(t.prefix)), el("span", delta > 0 ? "gain" : "",
        !Number.isFinite(delta) ? "—" : delta > 0 ? "+" + delta : delta));
    rows.append(row);
  }
  rows.scrollTop = 0;
  $("impactNote").textContent = (sample ? "从完整示例开始" : "保留原有缺口") +
    "，每次只移除一片。" + (p.whole.frames === p.prefix.frames ?
      "原有 " + p.whole.frames + " 帧。" :
      "基准为完整簇 " + p.whole.frames + " 帧，含前缀 " + p.prefix.frames + " 帧。") +
    (sample ? "点一行预览，有新增帧时直接定位到第一帧。" : "对照结果不会改变当前导出。");
  $("impactChart").hidden = false;
  $("saveImpact").hidden = false;
}
$("impactSort").onchange = drawImpact;
$("saveImpact").onclick = () => {
  if (impact) saveFile(new Blob([JSON.stringify(impact, null, 2)], {type:"application/json"}),
    "webmrescue-loss-profile.json");
};
$("compare").onclick = async () => {
  if (!$("impact").hidden) return closeImpact();
  const token = ++impactToken;
  $("compare").setAttribute("aria-expanded", "true");
  $("impact").hidden = false;
  $("impactChart").hidden = $("saveImpact").hidden = true;
  $("impactNote").textContent = "正在逐片比较两种恢复策略…";
  try {
    const result = impact || await request("profile");
    if (token !== impactToken) return;
    if (result.error) {
      $("impactNote").textContent = issues[result.error] || "当前录制无法建立对照基准。";
    } else {
      impact = {schema_version: result.schema_version, loss_profile: result.loss_profile};
      drawImpact();
    }
  } catch {
    if (token !== impactToken) return;
    $("impactNote").textContent = "未完成逐片对照，请重新打开录屏。";
  }
  $("impact").scrollIntoView({block:"nearest"});
};

let backup, backupId;
function showBackup(result) {
  const target = $("restore");
  const active = Boolean(backup);
  const eligible = sample ? omitted.length > 0 : folder && report.integrity &&
    (report.missing.length || report.integrity.mismatched.length);
  target.hidden = !active && !eligible;
  target.disabled = false;
  $("restoreLabel").textContent = active ? (backup.used ? "撤回补片" : "结束核对") : sample ? "备份补片" : "选择备份";
  target.firstElementChild.replaceWith(icon(active ? "back" : "open"));
  target.title = active ? "恢复补片前的输入" : sample ?
    "按录制时的 SHA-256 清单核对示例备份中的 03、00、07 号和一份损坏副本" :
    "选择一个或多个备份文件，在本机按清单核对 SHA-256";
  if (result.backupError) notify(issues[result.backupError] || "无法核对备份。已保留原始输入。");
  if (!active) return;
  const {fills, used, candidates, unresolved} = backup;
  const after = report.segments.reduce((n, s) => n + s.frames, 0);
  const found = fills.length > 5 ? "补回 " + fills.length + " 片" : fills.length ?
    "补回 " + fills.map(f => two(f.chunk)).join("、") + " 号" : "未找到匹配备份";
  const note = $("repairNote");
  note.hidden = false;
  note.classList.toggle("unmatched", !used);
  const summary = el("strong", "", found + " · " + result.before + " → " + after + " 帧");
  const source = sample ? "示例备份含 03、00、07 号和一份损坏副本。" : "";
  const tail = unresolved.length ? "，仍有 " + unresolved.length + " 片未找回" : "";
  note.replaceChildren(summary, el("span", "", source + "按 SHA-256 核对 " +
    candidates + " 个文件，采用 " + used + " 个" + tail + "。"));
  if (result.recoveredFrame) {
    const frame = result.recoveredFrame;
    const jump = button("link", "定位补回画面", async () => {
      const version = generation;
      await select(frame.segment_index, false);
      if (version === generation && selection === frame.segment_index && currentUrl) {
        video.pause();
        video.currentTime = frame.pts_ms / 1000;
        $("viewer").scrollIntoView({block:"nearest"});
      }
    });
    jump.textContent = "查看 " + time(frame.pts_ms) + " 画面";
    note.append(jump);
  }
  if (sample) markSlots();
}
async function tryBackups(files) {
  const version = generation;
  $("restore").disabled = true;
  $("restoreLabel").textContent = "核对中…";
  try {
    const catalog = sample ? JSON.stringify(JSON.parse($("catalogs").textContent)[$("examples").value]) : "";
    const result = await request("stageBackups", {files, catalog, missing:omitted});
    if (version !== generation) return;
    if (result.ready) return analyze(omitted, undefined, false, false, result.ready);
    notify(issues[result.error] || "核对中断，请重新选择备份。");
  } catch {
    if (version === generation) notify("备份读取失败，原恢复结果已保留。请重新选择文件。");
  } finally {
    if (version === generation) showBackup({});
  }
}
$("restore").onclick = () => {
  if (backup) return analyze(omitted);
  if (sample) return tryBackups([]);
  $("backupInput").click();
};
$("backupInput").onchange = () => {
  const files = Array.from($("backupInput").files);
  $("backupInput").value = "";
  if (files.length && !sample && folder && report?.integrity) tryBackups(files);
};

function toggleSlot(index) {
  const next = omitted.includes(index) ? omitted.filter(i => i !== index) :
    $("multi").checked ? [...omitted, index] : [index];
  analyze(next);
}
function markSlots() {
  $("slotHint").textContent = $("multi").checked ?
    "已缺 " + omitted.length + " 片，再次选择可逐片还原。" : "选择一个编号，查看该分片丢失后的结果。";
  if (backup) $("slotHint").textContent = "切换缺片编号会退出本次备份核对。";
  [...$("slots").children].forEach((node, i) => {
    node.setAttribute("aria-pressed", String(omitted.includes(i)));
    node.replaceChildren(two(i));
    const filled = backup?.fills.some(f => f.chunk === i);
    node.classList.toggle("filled", Boolean(filled));
    node.setAttribute("aria-label", filled ? two(i) + " 号已从备份补回，点击还原" : "模拟缺少 " + i + " 号分片");
    if (omitted.includes(i)) node.prepend(icon(filled ? "check" : "close"));
  });
  $("reset").disabled = omitted.length === 0;
}
async function analyze(missing, file, initialPrefix = false, seekPrefix = false, useBackup) {
  backup = backupId = undefined;
  $("repairNote").replaceChildren();
  $("repairNote").hidden = true;
  $("restore").disabled = true;
  if (file !== undefined) $("restore").hidden = true;
  if ($("edges").open) $("edges").close();
  $("viewBreak").hidden = true;
  $("viewBreak").onclick = null;
  const version = ++generation;
  const load = file !== undefined || !worker;
  const isSample = load ? !file : sample;
  if (load) prepareCuts(isSample && $("examples").value === "late");
  closeImpact();
  $("compare").disabled = true;
  $("compare").hidden = cut !== "0" || (!isSample && !(load ? file?.entries : folder));
  if (load) {
    impact = undefined;
    $("impactRows").replaceChildren();
    $("impactSort").value = "gain";
  }
  if (load) {
    $("prefix").checked = initialPrefix;
    $("multi").checked = missing.length > 1;
    video.muted = true;
    soundState();
    $("sound").hidden = true;
    $("audioPolicy").hidden = true;
    $("prefixPolicy").hidden = false;
    $("viewer").classList.remove("hasAudio");
  }
  $("screen").classList.remove("checker");
  $("prefix").disabled = true;
  $("benefit").textContent = "";
  selection = -1;
  report = null;
  packing = false;
  verification = null;
  envelopes = [];
  // Reset both the previous drawing and any outstanding seek targets.
  const canvas = $("wave");
  canvas.getContext("2d")?.clearRect(0, 0, canvas.width, canvas.height);
  $("firstSound").onclick = $("warmSound").onclick = null;
  $("verify").hidden = true;
  $("validation").removeAttribute("data-state");
  notify("");
  clearPlayer("正在分析录屏…");
  $("report").disabled = true;
  displayedTrace = undefined;
  archiveState();
  $("summary").textContent = "正在分析录屏…";
  for (const key of ["segments", "timeline", "scale", "validation"]) $(key).replaceChildren();
  sample = isSample;
  if (load) {
    folder = Boolean(file?.entries);
    $("examples").hidden = !sample;
    $("kind").hidden = sample;
    $("kind").textContent = folder ? "分片目录" : "本地文件";
    $("name").textContent = file?.name || (cut === "0" ?
      $("examples").selectedOptions[0].dataset.title : "音轨断点");
    $("meta").textContent = "";
  }
  $("name").title = $("name").textContent;
  $("simulation").hidden = !sample || cut !== "0";
  $("sample").hidden = sample;
  omitted = missing;
  try {
    let chunks;
    if (load) startWorker();
    if (load && !folder) {
      chunks = file ? [new Uint8Array(await file.arrayBuffer())] :
        JSON.parse($("demo").textContent)[$("examples").value].map(bytes);
      if (sample && cut !== "0") {
        // A damaged sample is passed as a single file, exactly as it will
        // be saved. No lost-slot metadata or intact bytes reach the worker.
        damagedSample = cutAudioSample(chunks, cut);
        chunks = [new Uint8Array(await damagedSample.arrayBuffer())];
      }
      if (version !== generation) return;
      if (sample) {
        $("slots").replaceChildren();
        $("slots").classList.toggle("many", chunks.length > 16);
        $("slots").style.setProperty("--columns", chunks.length);
        $("slots").style.setProperty("--small", chunks.length >= 19 ? 5 : chunks.length === 18 ? 6 : 8);
        chunks.forEach((_, i) => {
          const b = button("", "模拟缺少 " + i + " 号分片", () => toggleSlot(i));
          $("slots").append(b);
        });
      }
    }
    markSlots();
    const action = !load ? "simulate" : folder ? "folder" : "load";
    const survey = file?.entries && !file.bounds &&
      !file.entries.some(([name]) => name === "capture.json");
    // A directory without a manifest sends names only until the user
    // confirms which slots existed in the original recording.
    const result = survey ? await request("survey", {
      names: file.entries.map(([name]) => name).filter(name => !name.includes("/"))
    }) : await request(action, {chunks, entries:file?.entries, bounds:file?.bounds, missing, backupId:useBackup});
    if (version !== generation) return;
    if (result.error) {
      clearPlayer("未读入录屏");
      $("summary").textContent = "无法分析分片";
      notify(issues[result.error] || "读取分片失败，请检查录屏清单。");
      return;
    }
    if (result.series) {
      clearPlayer("等待确认分片编号");
      $("summary").textContent = "尚未读取录屏";
      return confirmSeries(file, result.series, version);
    }
    report = result.report;
    backup = result.backup;
    if (backup) backupId = useBackup;
    showBackup(result);
    showCutResult();
    $("compare").disabled = false;
    render();
    if (!report.segments.length) return clearPlayer("无可预览片段");
    const index = seekPrefix ? report.segments.findIndex(s =>
      s.clusters.some(c => c.boundary === "prefix")) : -1;
    if (index < 0) return select(0, false);
    const added = report.segments[index].clusters.find(c => c.boundary === "prefix");
    await select(index, false);
    if (version === generation && selection === index && currentUrl) {
      video.currentTime = added.start_ms / 1000;
    }
  } catch {
    if (version !== generation) return;
    clearPlayer("分析未完成");
    $("summary").textContent = "无法分析录屏";
    notify("浏览器无法读取输入或启动分析。请用新版 Chrome 重新打开。");
  }
}
function confirmSeries(file, series, version) {
  const area = modal("确认原始分片编号");
  const {lowest, highest, files, pattern} = series;
  area.append(el("p", "", "未找到 capture.json。现有 " + files + " 个 " + pattern +
    " 文件，编号从 " + lowest + " 到 " + highest + "。"));
  area.append(el("p", "", "请按同一次录制的记录填写首尾编号，包含已丢失的首片或末片。"));
  const form = el("form", "bounds");
  function field(id, title) {
    const label = el("label", "", title);
    const input = el("input");
    input.id = id;
    input.inputMode = "numeric";
    input.autocomplete = "off";
    input.required = true;
    input.setAttribute("aria-describedby", "rangeStatus");
    label.append(input);
    form.append(label);
    return input;
  }
  const first = field("firstSlot", "首片编号");
  const last = field("lastSlot", "末片编号（含）");
  if (lowest === 0) first.value = "0";
  const status = el("output");
  status.id = "rangeStatus";
  status.setAttribute("for", "firstSlot lastSlot");
  const actions = el("div", "rangeActions");
  const cancel = el("button", "quiet", "取消");
  cancel.type = "button";
  cancel.onclick = () => $("dialog").close();
  const submit = el("button", "primary", "确认并分析");
  submit.type = "submit";
  actions.append(cancel, submit);
  form.append(status, actions);
  area.append(form);
  function update() {
    const a = Number(first.value), b = Number(last.value);
    const slots = b - a + 1;
    let error = "";
    if (!first.value || !last.value) error = "编号从 0 开始时，末片编号比总片数少 1。";
    else if (![first, last].every(i => /^\d{1,10}$/.test(i.value)) || Math.max(a, b) > 2147483646)
      error = "请填写 0 到 2147483646 之间的整数编号。";
    else if (a > lowest || b < highest) error = "编号范围需包含现有的 " + lowest + " 到 " + highest + " 号。";
    else if (slots > 65536) error = "最多支持 65,536 个分片，含缺片。";
    submit.disabled = Boolean(error);
    status.classList.toggle("warning", Boolean(first.value && last.value && (error || a < lowest)));
    status.textContent = error || "原录制共 " + slots + " 片，缺 " + (slots - files) +
      " 个文件。" + (a < lowest ? "首片缺失，只能查看诊断。" : "空文件也会按缺片处理。");
    return !error;
  }
  form.oninput = update;
  update();
  (first.value ? last : first).focus();
  form.onsubmit = event => {
    event.preventDefault();
    if (version !== generation || !update()) return;
    const bounds = {first:Number(first.value), last:Number(last.value)};
    $("dialog").close();
    analyze([], {...file, bounds});
  };
  $("dialog").addEventListener("close", () => {
    form.remove();
    if (version !== generation) return;
    clearPlayer("未读取分片");
    $("summary").textContent = "已取消分析";
    $("import").focus();
  }, {once:true});
}
$("import").onclick = () => {
  const area = modal("打开本地录屏");
  function option(id, symbol, title, description) {
    const node = button("pick", title, () => {
      $("dialog").close();
      $(id).click();
    });
    const info = el("span", "", title);
    info.append(el("small", "", description));
    node.append(icon(symbol), info);
    area.append(node);
  }
  option("fileInput", "file", "选择 WebM 文件", "分析单个录屏或已导出的片段。");
  if ("webkitdirectory" in $("folderInput")) {
    option("folderInput", "open", "选择分片文件夹", "按 capture.json 读取，或确认 .bin、.part 分片的原始编号。");
  }
  area.append(el("p", "", "支持单路 VP8 或特定 Chrome VP8 + Opus 录制，最大 256 MiB。选取文件夹时，浏览器会列出目录内文件，页面只读取清单和指定的分片。没有清单时，请选择直接放置同一组分片的文件夹。所有数据留在本机。"));
};
$("folderInput").onchange = () => {
  const files = Array.from($("folderInput").files);
  $("folderInput").value = "";
  if (!files.length) return;
  const name = files[0].webkitRelativePath.split("/")[0];
  const entries = files.map(f => [f.webkitRelativePath.slice(name.length + 1), f]);
  analyze([], {name, entries});
};
$("fileInput").onchange = () => {
  const file = $("fileInput").files[0];
  $("fileInput").value = "";
  if (!file) return;
  if (file.size > 268435456 || !file.size) return notify("请选择不超过 256 MiB 的非空 WebM 文件。");
  analyze([], file);
};
$("prefix").onchange = () => analyze(omitted, undefined, false, false, backupId);
$("examples").onchange = $("sample").onclick = () => {
  cut = "0";
  return analyze($("examples").value === "late" ? [] : [7], null);
};
for (const choice of $("audioLab").querySelectorAll("[data-cut]")) {
  choice.onclick = () => {
    if (choice.dataset.cut === cut && !omitted.length) return;
    cut = choice.dataset.cut;
    return analyze([], null);
  };
}
$("saveDamaged").onclick = () => {
  if (damagedSample && sample && cut !== "0") {
    saveFile(damagedSample, "audio-gap-" + cut + ".webm");
  }
};
$("reset").onclick = () => analyze([]);
$("multi").onchange = () => {
  if (!$("multi").checked && omitted.length > 1) analyze(omitted.slice(-1));
  else markSlots();
};
matchMedia("(max-width: 530px)").onchange = () => {
  if (report) { timeline(); markSelected(); }
};
// Shared links can select built-in scenarios only. Reject
// invalid, duplicate or out-of-range slots as a whole. Local data never goes
// into the URL, and changing a fragment cannot open files or start downloads.
function initialExample() {
  const hash = location.hash;
  const lab = /^#audio-gap(?:=(1|2|mixed))?$/.exec(hash);
  if ((lab || hash === "#late-audio") && $("examples").querySelector('option[value="late"]')) {
    cut = lab ? lab[1] || "1" : "0";
    $("examples").value = "late";
    return analyze([], null);
  }
  const match = hash.length <= 80 && /^#missing=(\d{1,2}(?:,\d{1,2})*)(?:&prefix=(0|1))?$/.exec(hash);
  if (match) {
    const slots = match[1].split(",").map(Number);
    if (slots.every(i => i < 16) && new Set(slots).size === slots.length) {
      return analyze(slots, null, match[2] === "1");
    }
  }
  return analyze([7], null);
}
initialExample();
