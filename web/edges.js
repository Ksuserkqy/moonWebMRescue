// Each side follows actual video timestamps within a single segment.
// Inspection has no effect on the export plan, trace or verification cursor.
const edges = $("edges");
$("edgeDismiss").onclick = () => edges.close();
edges.onclose = () => {
  if (edges.open) return;
  $("edgeViews").replaceChildren();
  if (worker) request("closePictures").catch(() => {});
};

function inspectGap(gap, right) {
  video.pause();
  const summary = $("edgeSummary");
  summary.replaceChildren(icon("split"), el("strong", "", gapLabel(gap)));
  if (gap.discontinuity) {
    summary.append(el("span", "", "音频 " + time(gap.discontinuity.before_ms) +
      " – " + time(gap.discontinuity.after_ms) + " · 两侧分别解码"));
  } else if (gap.start_ms != null && gap.resume_ms != null) {
    summary.append(el("span", "", "跳过 " + time(gap.start_ms) + " – " + time(gap.resume_ms)));
  }
  $("edgeViews").replaceChildren();
  edges.showModal();
  edges.scrollTop = 0;
  addEdge(right - 1, "before");
  addEdge(right, "after");
}

function addEdge(index, side) {
  const left = side === "before";
  const segment = media(index);
  const name = left ? "中断前" : "恢复后";
  const panel = el("section", "edge");
  panel.dataset.side = side;
  panel.setAttribute("aria-label", name);
  $("edgeViews").append(panel);
  const heading = el("div", "edgeHeading");
  heading.append(el("strong", "", name));
  panel.append(heading);
  if (!segment) {
    panel.append(el("div", "noEdge", "这一侧没有保留画面"));
    return;
  }

  const version = generation;
  const valid = () => edges.open && version === generation && panel.isConnected;
  const first = left ? segment.last_ms : segment.start_ms;
  const badge = el("span");
  heading.append(badge);
  const screen = el("div", "edgeScreen");
  const canvas = el("canvas");
  const message = el("span");
  screen.append(canvas, message);
  const controls = el("div", "edgeControls");
  const stamp = el("strong", "edgeTime");
  const back = button("plain", name + "上一帧", () => move(-1));
  const forward = button("plain", name + "下一帧", () => move(1));
  back.append(icon("step"));
  forward.append(icon("step"));
  const reset = button("link", name + "回到断点", () => load(first));
  reset.append(icon("reset"), "回到断点");
  controls.append(back, stamp, forward, reset);
  const evidence = el("div", "edgeSource");
  const foot = el("div", "edgeFoot");
  const status = el("span");
  status.setAttribute("role", "status");
  const save = button("link", name + "保存 PNG", () => {
    const at = current;
    canvas.toBlob(blob => {
      if (!valid() || at !== current) return;
      if (blob) saveFile(blob, "frame-" + two(index + 1) + "-" + at + "ms.png");
      else status.textContent = "无法生成 PNG";
    });
  });
  save.append(icon("download"), "保存 PNG");
  foot.append(status, save);
  panel.append(screen, controls, evidence, foot);

  let neighbors, current, busy = false;
  function move(direction) {
    const frame = direction < 0 ? neighbors?.before : neighbors?.after;
    if (frame?.segment_index === index) load(frame.pts_ms);
  }
  panel.onkeydown = event => {
    if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
    event.preventDefault();
    move(event.key === "ArrowLeft" ? -1 : 1);
  };
  function update() {
    for (const [control, enabled] of [[back, neighbors?.before?.segment_index === index],
        [forward, neighbors?.after?.segment_index === index], [reset, current !== first]]) {
      // Retain keyboard focus while work is in flight and at either boundary.
      control.setAttribute("aria-disabled", String(busy || !enabled));
    }
  }

  async function load(ms) {
    if (busy || ms === current || !valid()) return;
    busy = true;
    neighbors = undefined;
    current = ms;
    update();
    canvas.hidden = true;
    screen.classList.remove("alpha");
    message.textContent = "正在解码…";
    badge.textContent = "片段 " + two(index + 1);
    stamp.textContent = time(ms);
    evidence.replaceChildren();
    save.disabled = true;
    status.textContent = "";
    let result;
    try {
      result = await request("picture", {index:ms, side});
      if (!valid()) return;
      const frame = result.window?.exact;
      if (!frame || frame.segment_index !== index || frame.pts_ms !== ms) throw new Error("packet");
      neighbors = result.window;
      badge.textContent += frame.key ? " · 关键帧" : " · 预测帧";
      for (const [kind, span] of [["VP8", frame.source], ["Alpha", frame.alpha]]) {
        if (!span) continue;
        const line = el("div");
        line.append(kind + " ", el("code", "", spanText(span)), " · " + span.bytes + " 字节");
        evidence.append(line);
      }
      if (!result.bitmap) throw new Error(result.reason);
      canvas.width = result.bitmap.width;
      canvas.height = result.bitmap.height;
      canvas.getContext("2d").drawImage(result.bitmap, 0, 0);
      canvas.setAttribute("aria-label", name + " " + ms + " 毫秒的画面");
      screen.classList.toggle("alpha", Boolean(frame.alpha));
      canvas.hidden = false;
      message.textContent = "";
      status.textContent = result.frames === 1 ? "关键帧独立解码" :
        "从 " + time(result.key_ms) + " 解码 " + result.frames + " 帧";
      save.disabled = false;
    } catch (error) {
      message.textContent = decodeReasons[error.message] || "无法解码此帧";
      status.textContent = "未生成画面";
    } finally {
      result?.bitmap?.close();
      busy = false;
      update();
    }
  }
  load(first);
}
