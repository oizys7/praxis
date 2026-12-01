<script lang="ts">
/**
 * 打字机流状态（父组件 StudyView 维护：全局 chapter-delta 事件驱动）。
 * 放在独立 <script> 块以供父组件 import 复用类型。
 */
export interface StudyStreamState {
  /** 生成请求在飞（乐观置位；含打字机与「续看」两种形态） */
  active: boolean;
  /** 打字机形态：从头渐进揭示；false = 中途进入/已滚出视口的兜底形态 */
  typewriter: boolean;
  /** 已累积的原始 markdown（父侧节流刷新，避免逐 token 重渲染） */
  text: string;
  /** 生成失败信息（非空 = 失败态） */
  error: string | null;
}
</script>

<script setup lang="ts">
import {
  computed,
  onBeforeUnmount,
  onMounted,
  ref,
  watch,
  nextTick,
} from "vue";
import {
  BookOpenText,
  Highlighter,
  Quote,
  RotateCcw,
  TriangleAlert,
} from "lucide-vue-next";
import MarkdownContent from "@/components/MarkdownContent.vue";
import { newAnnotationId } from "@/composables/useStudy";
import type { Chapter, ChapterAnnotation } from "@/types/agent";

/**
 * StudyReader：研读页中栏——章节内容阅读与按需生成。
 *
 * 四种状态（互斥，优先级自上而下）：
 * - 未选章：居中提示；
 * - 失败态（stream.error 或 DB failed 章）：错误卡 + 重试；
 * - 打字机态（stream.active && typewriter && 未滚出视口）：纯文本渐进揭示
 *   （rAF 步进 + 光标，零 markdown 解析开销；用户上滚即离场 → 转全量渲染）；
 * - 全量渲染：MarkdownContent（marked + DOMPurify 红线不破）。
 * 流式中但非打字机形态（中途进入 / 用户已滚走）同样走 MarkdownContent，
 * 渲染父侧节流后的累积文本，终态以 get_plan 回读内容为准。
 *
 * 选区标注：document 级 mouseup + selectionchange 统一捕获中栏选区 →
 * 浮动「标注 / 引用」按钮 → 标注可选评论保存（quote 必填，comment 可选 =
 * 纯划线）；引用把 quote 抛给父组件灌入聊天输入区。
 * 标注持久高亮：annotations 变化后对全量态正文做 DOM 后处理（去空白
 * 匹配 quote → splitText 包 mark），幂等（先拆旧 mark 再重建，删除标注
 * 即同步消高亮）；纯 DOM API 操作，不碰 innerHTML（XSS 红线）。
 */
const props = defineProps<{
  chapter: Chapter | null;
  phaseIndex: number | null;
  chapterIndex: number | null;
  stream: StudyStreamState;
  /** 本章标注列表（父组件持有，保存/删除后回拉）；用于正文持久高亮 */
  annotations: ChapterAnnotation[];
}>();

const emit = defineEmits<{
  (e: "retry"): void;
  (e: "annotate", annotation: ChapterAnnotation): void;
  (e: "quoteChat", quote: string): void;
}>();

const KIND_LABELS: Record<string, string> = {
  concept: "概念",
  practice: "实操",
  project: "项目",
  review: "复习",
};

const kindLabel = computed(
  () => KIND_LABELS[props.chapter?.kind ?? ""] ?? null,
);

/** 权威正文：DB 回读优先；流刚结束、记录刷新前的空窗用累积文本兜底 */
const contentMd = computed(
  () => props.chapter?.contentMd || props.stream.text || "",
);

/** 章节级失败（DB 持久 failed 且无正文，且当前没有在飞的生成） */
const chapterFailed = computed(
  () =>
    !props.stream.active &&
    !props.stream.error &&
    !!props.chapter &&
    props.chapter.status === "failed" &&
    !props.chapter.contentMd,
);

// ---------------- 打字机（rAF 步进 + 滚动离场判定） ----------------

const rootEl = ref<HTMLElement | null>(null);
const shownLen = ref(0);
/** 打字机被用户「滚出可见区」后置位：转为全量渲染累积文本 */
const revealFull = ref(false);
let rafId = 0;
let following = false;

const displayedText = computed(() =>
  props.stream.text.slice(0, shownLen.value),
);

/** 打字机形态是否生效（未被离场判定接管） */
const showTypewriter = computed(
  () => props.stream.active && props.stream.typewriter && !revealFull.value,
);

function stopTypewriterLoop() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
  following = false;
}

/** rAF 主循环：步进揭示 + 跟随滚动（尾点保持可见） */
function typewriterFrame() {
  rafId = 0;
  const target = props.stream.text.length;
  if (shownLen.value < target) {
    const remaining = target - shownLen.value;
    shownLen.value = Math.min(
      target,
      shownLen.value + Math.max(3, Math.ceil(remaining * 0.12)),
    );
    if (following && rootEl.value) {
      rootEl.value.scrollTop = rootEl.value.scrollHeight;
    }
  }
  if (props.stream.active) rafId = requestAnimationFrame(typewriterFrame);
}

/**
 * 滚动处理（二合一）：
 * 1) 选区浮动件随滚动收起（评论浮层除外，输入中不骚扰）；
 * 2) 打字机离场判定——跟随滚动始终把内容底沿钉在可视区底，任何滚动后
 *    「底沿离开视口 32px 以上」只可能是用户主动滚走——此刻停掉打字机与
 *    跟随，转为全量 markdown 渲染（生成继续在后台累积，终态以 DB 回读
 *    为准）。不用 IntersectionObserver：流式增长中尾点在帧间频繁出入
 *    视口，IO 抖动会把正常跟随误判为离场。
 */
function onReaderScroll() {
  if (!annotating.value) pick.value = null;
  if (!following || !rootEl.value) return;
  const el = rootEl.value;
  if (el.scrollTop + el.clientHeight < el.scrollHeight - 32) {
    revealFull.value = true;
    stopTypewriterLoop();
  }
}

watch(
  () => props.stream.active,
  (active) => {
    stopTypewriterLoop();
    revealFull.value = false;
    if (active) {
      shownLen.value = 0;
      following = true;
      rafId = requestAnimationFrame(typewriterFrame);
    } else {
      shownLen.value = props.stream.text.length;
    }
  },
);

onMounted(() => {
  rootEl.value?.addEventListener("scroll", onReaderScroll, { passive: true });
  document.addEventListener("mouseup", onDocMouseup);
  document.addEventListener("selectionchange", onDocSelectionChange);
});
onBeforeUnmount(() => {
  stopTypewriterLoop();
  rootEl.value?.removeEventListener("scroll", onReaderScroll);
  if (selectionChangeTimer) {
    clearTimeout(selectionChangeTimer);
    selectionChangeTimer = 0;
  }
  teardownSelectionListeners();
});

// ---------------- 选区标注 ----------------

/** 浮动「标注」按钮位置与引用文本（null = 无有效选区） */
const pick = ref<{
  x: number;
  y: number;
  quote: string;
  /** 单块内选区的位置锚点（跨块/无法定位时为 null，回退 quote 文本匹配） */
  anchor: { block: number; start: number; length: number } | null;
} | null>(null);
/** 评论输入浮层 */
const annotating = ref(false);
const comment = ref("");

/** 选区引用文本上限：后端 quote 列有长度约束，超长截断保序 */
const QUOTE_MAX = 500;

/** 气泡几何估算（按钮 min-h-9 + 余量），用于避障判定与视口钳制 */
const BUBBLE_HALF = 60;
const BUBBLE_HEIGHT = 40;

/**
 * 气泡定位：默认悬在选区上方；若会压住章节头或正文标题（h2–h4），
 * 或顶部放不下，翻到选区下方（评审 P2：气泡曾盖住「本章要点」）。
 */
function bubblePosition(rect: DOMRect): { x: number; y: number } {
  const x = Math.min(
    Math.max(rect.left + rect.width / 2, 72),
    window.innerWidth - 72,
  );
  const collides = (y: number) => {
    const box = {
      left: x - BUBBLE_HALF,
      right: x + BUBBLE_HALF,
      top: y,
      bottom: y + BUBBLE_HEIGHT,
    };
    const overlaps = (r: DOMRect) =>
      !(
        r.right <= box.left ||
        r.left >= box.right ||
        r.bottom <= box.top ||
        r.top >= box.bottom
      );
    return [
      ...(rootEl.value?.querySelectorAll<HTMLElement>("header, h2, h3, h4") ??
        []),
    ].some((el) => overlaps(el.getBoundingClientRect()));
  };
  const above = Math.max(rect.top - 46, 8);
  const below = rect.bottom + 10;
  if (!collides(above)) return { x, y: above };
  if (below + BUBBLE_HEIGHT <= window.innerHeight - 8 && !collides(below)) {
    return { x, y: below };
  }
  return { x, y: above };
}

/** 文本节点归到宿主元素（元素节点则原样返回） */
function ownerElementOf(node: Node | null): HTMLElement | null {
  if (!node) return null;
  return node.nodeType === Node.TEXT_NODE
    ? node.parentElement
    : (node as HTMLElement);
}

/** 不参与标注/引用/高亮匹配的范围：页头、正文章节标题、语义重复导语 */
const EXCLUDED_SELECTOR = "header, h1, [data-study-exclude]";

/**
 * 正文中与页头语义重复的开头导语（LLM 固定以「本章解决…」开段）打排除
 * 标记：同一段文字在页面出现两次，文本匹配必然错位，索引不参与。
 */
function excludeRepeatedHead(content: HTMLElement): void {
  for (const el of content.querySelectorAll("[data-study-exclude]")) {
    delete (el as HTMLElement).dataset.studyExclude;
  }
  // 正文被 .markdown-code 包裹，firstElementChild 是包装层；从文档序找
  // 第一个标题/段落起跳，跳过开头标题后取其后的第一个段落
  let node: Element | null = content.querySelector("h1, h2, h3, h4, h5, h6, p");
  while (node && /^H[1-6]$/.test(node.tagName)) node = node.nextElementSibling;
  if (
    node?.tagName === "P" &&
    (node.textContent ?? "").trimStart().startsWith("本章解决")
  ) {
    (node as HTMLElement).dataset.studyExclude = "1";
  }
}

/**
 * 从当前窗口选区解析「标注」气泡（无有效选区即收起）。
 * 只响应锚点在中栏内部的选区；跨元素拖拽选区同样成立。
 */
/** 参与锚点定位的稳定块级选择器（叶子文本块；与高亮重建共用同一口径） */
const BLOCK_SELECTOR = "p, h2, h3, h4, h5, h6, li, pre, blockquote, td";

/**
 * 正文叶子块列表：内含其它块的包装层（如 blockquote > p 的 blockquote）
 * 被剔除，只留真正承載文本的块。列表顺序即锚点 anchorBlock 的块索引。
 */
function stableBlocks(content: HTMLElement): HTMLElement[] {
  return [...content.querySelectorAll<HTMLElement>(BLOCK_SELECTOR)].filter(
    (el) => !el.querySelector(BLOCK_SELECTOR),
  );
}

/**
 * (node, offset) 在块内去空白流中的序号：文本节点取该点之后第一个有效
 * 字符；起点落在尾部空白时向后借用下一有效字符；元素容器（选区从块边界
 * 开始）视为块首。
 */
function ownerOffset(index: TextIndex, node: Node, offset: number): number {
  if (node.nodeType !== Node.TEXT_NODE) return 0;
  const text = node as Text;
  for (let i = 0; i < index.owners.length; i++) {
    const item = index.owners[i]!;
    if (item.node === text && item.offset >= offset) return i;
  }
  // 该文本节点起点之后无有效字符：取它在 owners 中最后一项的下一项
  let last = -1;
  for (let i = 0; i < index.owners.length; i++) {
    if (index.owners[i]!.node === text) last = i;
  }
  return last >= 0 ? Math.min(last + 1, index.owners.length) : 0;
}

/**
 * 解析单块内选区的位置锚点（块索引 + 块内去空白起点 + 去空白长度）；
 * 跨块选区/无法定位返回 null（保存时不带锚点，回退 quote 文本匹配）。
 */
function selectionAnchor(
  content: HTMLElement,
  range: Range,
): { block: number; start: number; length: number } | null {
  const blocks = stableBlocks(content);
  const startEl = ownerElementOf(range.startContainer);
  const endEl = ownerElementOf(range.endContainer);
  const startBlock = startEl?.closest<HTMLElement>(BLOCK_SELECTOR) ?? null;
  const endBlock = endEl?.closest<HTMLElement>(BLOCK_SELECTOR) ?? null;
  if (!startBlock || startBlock !== endBlock || !blocks.includes(startBlock)) {
    return null;
  }
  const index = buildTextIndex(startBlock);
  const start = ownerOffset(index, range.startContainer, range.startOffset);
  const end = ownerOffset(index, range.endContainer, range.endOffset);
  const length = end - start;
  if (length <= 0) return null;
  return { block: blocks.indexOf(startBlock), start, length };
}

function evaluateSelection() {
  if (annotating.value) return;
  const selection = window.getSelection();
  const quote = (selection?.toString() ?? "").trim();
  if (!selection || selection.isCollapsed || !quote) {
    pick.value = null;
    return;
  }
  // 选区两端都必须落在全量正文内，且不落在章节标题（h1）或语义重复导语
  // （data-study-exclude）上：页头标题与正文 h1 是同一文本的两次呈现，
  // 选中它们只会产生错位的标注/引用
  const content = rootEl.value?.querySelector(
    "[data-study-content]",
  ) as HTMLElement | null;
  const range = selection.getRangeAt(0);
  const startEl = ownerElementOf(range.startContainer);
  const endEl = ownerElementOf(range.endContainer);
  if (
    !content ||
    !startEl ||
    !endEl ||
    !content.contains(startEl) ||
    !content.contains(endEl) ||
    startEl.closest(EXCLUDED_SELECTOR) ||
    endEl.closest(EXCLUDED_SELECTOR)
  ) {
    pick.value = null;
    return;
  }
  const rect = range.getBoundingClientRect();
  if (rect.width === 0 && rect.height === 0) {
    pick.value = null;
    return;
  }
  pick.value = {
    ...bubblePosition(rect),
    quote: quote.length > QUOTE_MAX ? `${quote.slice(0, QUOTE_MAX)}…` : quote,
    anchor: selectionAnchor(content, range),
  };
}

/** 浮动按钮/评论浮层自身的 mouseup 不参与选区捕获（否则点「标注」会先清选区） */
function onDocMouseup(event: MouseEvent) {
  const button = event.target as HTMLElement | null;
  if (button?.closest("[data-study-annotate], [data-study-annotate-pop]")) {
    return;
  }
  evaluateSelection();
}

/**
 * 选区监听统一收口在 document：拖拽跨行/跨段选区常在阅读器外松开鼠标
 * （拖出中栏或窗口边缘自动滚动），section 自身的 mouseup 收不到，入口就
 * 丢了。selectionchange 兜底键盘选区（Shift+方向键）；节流避免拖拽中途
 * 高频触发，落点在拖拽结束后一帧。
 */
let selectionChangeTimer = 0;

function onDocSelectionChange() {
  if (annotating.value) return;
  if (selectionChangeTimer) clearTimeout(selectionChangeTimer);
  selectionChangeTimer = window.setTimeout(() => {
    selectionChangeTimer = 0;
    evaluateSelection();
  }, 180);
}

function openAnnotate() {
  if (!pick.value) return;
  annotating.value = true;
  comment.value = "";
}

/** 选区引用到聊天：清选区态后把 quote 交给父组件（灌入聊天输入区） */
function quoteToChat() {
  if (!pick.value) return;
  emit("quoteChat", pick.value.quote);
  pick.value = null;
  window.getSelection()?.removeAllRanges();
}

function cancelAnnotate() {
  annotating.value = false;
  pick.value = null;
}

function saveAnnotate() {
  if (!pick.value || props.phaseIndex === null || props.chapterIndex === null) {
    cancelAnnotate();
    return;
  }
  const { anchor } = pick.value;
  emit("annotate", {
    id: newAnnotationId(),
    phaseIndex: props.phaseIndex,
    chapterIndex: props.chapterIndex,
    quote: pick.value.quote,
    comment: comment.value.trim(),
    createdAt: new Date().toISOString(),
    // 位置锚点仅在单块内选区存在：重建高亮不再做文本匹配
    ...(anchor
      ? {
          anchorBlock: anchor.block,
          anchorStart: anchor.start,
          anchorLength: anchor.length,
        }
      : {}),
  });
  annotating.value = false;
  pick.value = null;
  window.getSelection()?.removeAllRanges();
}

/** 浮层打开期间：点击别处即收起（滚动收起走 onReaderScroll 的统一处理） */
function onDocPointerDown(event: PointerEvent) {
  if (!pick.value && !annotating.value) return;
  const target = event.target as HTMLElement | null;
  // 浮层与触发按钮内部的按压不算「点别处」
  if (target?.closest("[data-study-annotate-pop], [data-study-annotate]")) {
    return;
  }
  if (annotating.value) {
    // 评论浮层打开时点外部：关闭浮层（含清选区状态）
    cancelAnnotate();
    return;
  }
  pick.value = null;
}

function teardownSelectionListeners() {
  document.removeEventListener("pointerdown", onDocPointerDown, true);
  document.removeEventListener("mouseup", onDocMouseup);
  document.removeEventListener("selectionchange", onDocSelectionChange);
}

watch(annotating, (open) => {
  if (open) {
    document.addEventListener("pointerdown", onDocPointerDown, true);
  } else {
    document.removeEventListener("pointerdown", onDocPointerDown, true);
  }
});

// ---------------- 标注定位与持久高亮（跨元素选区的去空白匹配共用） ----------------

interface TextIndex {
  /** 去空白字符的来源节点与节点内偏移（与 haystack 逐字符对齐） */
  owners: { node: Text; offset: number }[];
  /** 根内全部文本节点去空白拼接的长串 */
  haystack: string;
}

/**
 * 跨元素选区的引用定位/高亮共同底座：选区文本会夹入换行，且加粗/行内代码
 * 会把一句话切成多个文本节点，逐字面匹配必然漏配。把根内全部文本节点拼成
 * 去空白长串并记录每个字符的来源节点，再依次尝试「整段规范化 quote →
 * 各行 ≥6 字规范化片段」。
 */
function buildTextIndex(root: HTMLElement): TextIndex {
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const owners: TextIndex["owners"] = [];
  let haystack = "";
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const el = (node as Text).parentElement;
    // 页头/章节标题/导语段不进索引：文本匹配不会命中重复呈现的标题
    if (el?.closest(EXCLUDED_SELECTOR)) continue;
    const text = node.textContent ?? "";
    // 按码元遍历（不用 for-of）：owners 与 haystack 必须逐字符对齐
    for (let i = 0; i < text.length; i++) {
      if (/\s/.test(text[i]!)) continue;
      owners.push({ node: node as Text, offset: i });
      haystack += text[i];
    }
  }
  return { owners, haystack };
}

function findQuote(index: TextIndex, quote: string) {
  const segments = [quote.replace(/\s+/g, "")];
  for (const line of quote.split(/\r?\n/)) {
    const norm = line.replace(/\s+/g, "");
    if (norm.length >= 6) segments.push(norm);
  }
  for (const segment of segments) {
    const at = index.haystack.indexOf(segment);
    if (at >= 0) return { at, len: segment.length };
  }
  return null;
}

/**
 * 定位标注：优先按高亮锚点 id（mark[data-annotation-id]）直达——文本匹配
 * 只作回退（正文改写后高亮重建失败时）；命中块滚入视口并闪烁。
 */
function locateQuote(quote: string, annotationId?: string) {
  const root = rootEl.value;
  if (!root || !quote.trim()) return;
  let el: HTMLElement | null = null;
  if (annotationId) {
    el = root.querySelector<HTMLElement>(
      `mark[data-study-annotation][data-annotation-id="${CSS.escape(annotationId)}"]`,
    );
  }
  if (!el) {
    // 文本匹配限制在全量正文内（与高亮/选区同一索引口径，页头不参与）
    const content = root.querySelector("[data-study-content]");
    if (!content) return;
    const index = buildTextIndex(content as HTMLElement);
    const hit = findQuote(index, quote);
    if (!hit) return;
    el = index.owners[hit.at]?.node.parentElement ?? null;
  }
  if (!el) return;
  const block =
    el.closest<HTMLElement>("p, h2, h3, h4, li, pre, blockquote, td") ?? el;
  block.scrollIntoView({ block: "center", behavior: "instant" });
  block.classList.remove("annotation-flash");
  // 强制重排重启 CSS 动画（同一元素连续定位时闪烁可复现）
  void block.offsetWidth;
  block.classList.add("annotation-flash");
  window.setTimeout(() => block.classList.remove("annotation-flash"), 1800);
}

/**
 * 把去空白命中区间包进 mark：同一来源节点的贡献字符在 owners 上连续，
 * 取节点内 [minOffset, maxOffset) 后从文档序后往前逐节点 splitText 两次
 * （先尾后首）分离命中段再包裹，前面的切分不影响后面的偏移。
 */
function wrapRange(
  owners: TextIndex["owners"],
  at: number,
  len: number,
  annotationId?: string,
): boolean {
  const first = owners[at]?.node.parentElement;
  if (first?.closest("mark[data-study-annotation]")) return false; // 已高亮：幂等跳过
  const spans = new Map<Text, { start: number; end: number }>();
  for (let i = at; i < at + len; i++) {
    const item = owners[i]!;
    const cur = spans.get(item.node);
    if (cur) {
      cur.start = Math.min(cur.start, item.offset);
      cur.end = Math.max(cur.end, item.offset + 1);
    } else {
      spans.set(item.node, { start: item.offset, end: item.offset + 1 });
    }
  }
  // owners 插入序即文档序；倒序处理保证 splitText 后的偏移不失真
  for (const [node, span] of [...spans.entries()].reverse()) {
    node.splitText(span.end); // 尾段分离（返回值弃置，留在原地）
    const mid = node.splitText(span.start); // 命中段成为独立节点
    const mark = document.createElement("mark");
    mark.dataset.studyAnnotation = "";
    // 锚点 id：标注列表跳转按 mark 直达，不再依赖文本重匹配
    if (annotationId) mark.dataset.annotationId = annotationId;
    mark.className = "annotation-mark";
    mid.parentNode?.insertBefore(mark, mid);
    mark.appendChild(mid);
  }
  return true;
}

/**
 * 标注持久高亮：仅全量态（data-study-content 已渲染）执行；先拆全部旧
 * mark 再重建——保存/删除/切章后与 annotations 列表始终最终一致。
 */
function highlightAnnotations() {
  const root = rootEl.value;
  const content = root?.querySelector("[data-study-content]");
  if (!root || !content) return;
  for (const mark of root.querySelectorAll("mark[data-study-annotation]")) {
    mark.replaceWith(...mark.childNodes);
  }
  excludeRepeatedHead(content as HTMLElement);
  if (!props.annotations.length) return;
  // 全篇索引惰性构建：仅存在无锚点/锚点失效的标注时才需要（文本匹配回退）
  let fullIndex: TextIndex | null = null;
  const fullIndexFor = (): TextIndex =>
    (fullIndex ??= buildTextIndex(content as HTMLElement));
  const blocks = stableBlocks(content as HTMLElement);
  for (const annotation of props.annotations) {
    if (!annotation.quote.trim()) continue;
    let hit: { at: number; len: number } | null = null;
    let owners: TextIndex["owners"] | null = null;
    const { anchorBlock, anchorStart, anchorLength } = annotation;
    if (
      anchorBlock != null &&
      anchorStart != null &&
      anchorLength != null &&
      anchorBlock >= 0 &&
      anchorBlock < blocks.length &&
      anchorLength > 0
    ) {
      // 位置锚点直达：不再依赖 quote 文本匹配（正文改写后仍精准）
      const index = buildTextIndex(blocks[anchorBlock]!);
      const start = anchorStart;
      const len = Math.min(anchorLength, index.owners.length - start);
      if (start >= 0 && len > 0) {
        hit = { at: start, len };
        owners = index.owners;
      }
    }
    if (!hit) {
      const index = fullIndexFor();
      hit = findQuote(index, annotation.quote);
      owners = index.owners;
    }
    if (hit && owners) wrapRange(owners, hit.at, hit.len, annotation.id);
  }
}

watch(
  () => [props.annotations, contentMd.value] as const,
  () => void nextTick(highlightAnnotations),
);
onMounted(() => void nextTick(highlightAnnotations));

/** 评论浮层定位（模板不可直接访问 window，视口钳制在脚本内完成） */
const popStyle = computed(() => {
  const x = pick.value ? pick.value.x : 0;
  const y = pick.value ? pick.value.y : 0;
  return {
    left: `${Math.min(Math.max(x - 160, 8), window.innerWidth - 328)}px`,
    top: `${Math.max(y - 8, 8)}px`,
  };
});

defineExpose({ locateQuote });
</script>

<template>
  <section
    ref="rootEl"
    data-study-reader
    class="scroll-stable min-h-0 min-w-0 flex-1 overflow-y-auto"
  >
    <div class="mx-auto w-full max-w-[760px] px-5 py-8 sm:px-8">
      <!-- 未选章空态 -->
      <div
        v-if="!chapter"
        class="flex flex-col items-center gap-3 py-24 text-center"
      >
        <BookOpenText class="h-10 w-10 text-primary/40" aria-hidden="true" />
        <p class="font-medium">从左侧选择一章开始研读</p>
        <p class="max-w-sm text-sm text-muted-foreground">
          空章节会在选中后自动按需生成正文；已生成章节直接进入阅读。
        </p>
      </div>

      <template v-else>
        <!-- 章节头：标题 + 元信息（quiet，不抢正文） -->
        <header class="border-b pb-5">
          <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
            <h2 class="font-display text-2xl font-semibold leading-snug">
              {{ chapter.title }}
            </h2>
            <span v-if="kindLabel" class="text-xs text-muted-foreground">
              {{ kindLabel }}
            </span>
          </div>
          <div
            v-if="chapter.week != null || chapter.estimatedHours != null"
            class="mt-2 flex items-center gap-2 text-xs text-muted-foreground"
          >
            <span
              v-if="chapter.week != null"
              class="rounded-md bg-secondary-2 px-1.5 py-0.5"
              >第 {{ chapter.week }} 周</span
            >
            <span v-if="chapter.estimatedHours != null"
              >预计 ≈ {{ chapter.estimatedHours }}h</span
            >
          </div>
          <p
            v-if="chapter.summary"
            class="mt-2 text-sm leading-relaxed text-muted-foreground"
          >
            {{ chapter.summary }}
          </p>
        </header>

        <!-- 失败态：本次生成失败或章节持久 failed，可重试 -->
        <div
          v-if="stream.error || chapterFailed"
          class="mt-8 rounded-lg border border-destructive/40 bg-destructive-1 px-4 py-5 text-center"
          role="alert"
        >
          <TriangleAlert
            class="mx-auto h-6 w-6 text-destructive"
            aria-hidden="true"
          />
          <p class="mt-2 text-sm font-medium text-destructive">
            本章内容生成失败
          </p>
          <p
            v-if="stream.error"
            class="mt-1 break-all text-xs text-muted-foreground"
          >
            {{ stream.error }}
          </p>
          <p v-else class="mt-1 text-xs text-muted-foreground">
            上一次生成未完成，可重试。
          </p>
          <button
            type="button"
            data-study-retry
            class="mt-3 inline-flex min-h-9 items-center gap-1.5 rounded-lg border bg-card px-3 text-sm transition-colors hover:border-primary/40 hover:text-primary"
            @click="emit('retry')"
          >
            <RotateCcw class="h-3.5 w-3.5" aria-hidden="true" />
            重试生成
          </button>
        </div>

        <!-- 打字机态：纯文本渐进揭示（rAF），零 markdown 解析开销 -->
        <div v-else-if="showTypewriter" class="mt-7" data-study-typewriter>
          <p
            v-if="stream.text"
            class="whitespace-pre-wrap break-words text-foreground/90"
            :style="{
              fontSize: 'var(--reader-font-size, 17px)',
              lineHeight: 'var(--reader-line-height, 1.95)',
            }"
          >
            {{ displayedText }}<span class="study-caret" aria-hidden="true" />
          </p>
          <p
            v-else
            class="flex items-center gap-2 text-sm text-muted-foreground"
          >
            <span
              class="h-3.5 w-3.5 animate-spin rounded-full border-2 border-primary border-t-transparent"
            />
            Agent 正在生成本章内容…
          </p>
        </div>

        <!-- 生成中（非打字机：中途进入 / 已滚出视口 / 尾段空窗） -->
        <div v-else-if="stream.active" class="mt-7">
          <p class="flex items-center gap-2 text-sm text-muted-foreground">
            <span
              class="h-3.5 w-3.5 animate-spin rounded-full border-2 border-primary border-t-transparent"
            />
            正在生成本章内容…
          </p>
          <div v-if="stream.text" data-study-content class="mt-5 opacity-80">
            <MarkdownContent :content-md="stream.text" />
          </div>
        </div>

        <!-- 全量渲染：marked + DOMPurify（权威正文） -->
        <div v-else-if="contentMd" data-study-content class="reader-body mt-7">
          <MarkdownContent :content-md="contentMd" />
        </div>

        <!-- 空章节 & 无在飞请求：极短窗口（选中即自动发起） -->
        <p v-else class="mt-8 text-sm text-muted-foreground">
          本章尚未生成内容，正在准备…
        </p>
      </template>
    </div>

    <!-- 选区浮动按钮组：标注 / 引用到聊天 -->
    <div
      v-if="pick && !annotating"
      class="fixed z-50 -translate-x-1/2"
      :style="{ left: `${pick.x}px`, top: `${pick.y}px` }"
    >
      <div
        class="flex items-center gap-1 rounded-full border bg-popover p-1 shadow-lg"
        data-study-annotate
      >
        <button
          type="button"
          class="flex min-h-8 items-center gap-1.5 rounded-full px-3 text-xs font-medium transition-colors hover:border-primary/40 hover:text-primary"
          @click="openAnnotate"
        >
          <Highlighter class="h-3.5 w-3.5" aria-hidden="true" />
          标注
        </button>
        <button
          type="button"
          data-study-quote-chat
          class="flex min-h-8 items-center gap-1.5 rounded-full px-3 text-xs font-medium transition-colors hover:border-primary/40 hover:text-primary"
          @click="quoteToChat"
        >
          <Quote class="h-3.5 w-3.5" aria-hidden="true" />
          引用
        </button>
      </div>
    </div>

    <!-- 标注评论浮层：quote 必填已带，comment 可选（纯划线直接保存） -->
    <div
      v-if="annotating && pick"
      data-study-annotate-pop
      class="fixed z-50 w-80 max-w-[calc(100vw-2rem)] rounded-xl border bg-popover p-3 shadow-xl"
      :style="popStyle"
    >
      <p
        class="max-h-24 overflow-y-auto break-words rounded-lg bg-muted px-2.5 py-2 text-xs leading-relaxed text-muted-foreground"
      >
        {{ pick.quote }}
      </p>
      <textarea
        v-model="comment"
        rows="3"
        aria-label="标注评论（可选）"
        placeholder="写点想法（可选，直接保存即为纯划线）"
        class="mt-2 w-full resize-none rounded-lg border bg-card px-2.5 py-2 text-sm outline-none focus:ring-2 focus:ring-ring"
        @keydown.esc.stop.prevent="cancelAnnotate"
      />
      <div class="mt-2 flex justify-end gap-2">
        <button
          type="button"
          class="min-h-8 rounded-lg px-3 text-xs text-muted-foreground hover:bg-muted"
          @click="cancelAnnotate"
        >
          取消
        </button>
        <button
          type="button"
          data-study-annotate-save
          class="min-h-8 rounded-lg bg-primary px-3 text-xs font-medium text-primary-foreground hover:bg-primary-4"
          @click="saveAnnotate"
        >
          保存标注
        </button>
      </div>
    </div>
  </section>
</template>

<style scoped>
/* 打字机光标：随正文行高呼吸，不出现在读屏输出（aria-hidden） */
.study-caret {
  display: inline-block;
  width: 2px;
  height: 1.05em;
  margin-left: 2px;
  vertical-align: -0.15em;
  background: hsl(var(--primary));
  animation: praxis-caret-blink 0.9s steps(1) infinite;
}
@keyframes praxis-caret-blink {
  50% {
    opacity: 0;
  }
}
</style>
