<script setup lang="ts">
import {
  computed,
  nextTick,
  onBeforeUnmount,
  onMounted,
  ref,
  useId,
  watch,
} from "vue";
import type { HTMLAttributes } from "vue";
import { Check, ChevronDown } from "lucide-vue-next";
import { cn } from "@/lib/utils";

/**
 * Select 组件：自绘 Listbox 下拉（触发器 + Teleport 弹层）。
 *
 * 原生 <select> 的弹出列表由系统渲染，无法参与应用主题（Windows 上弹层
 * 是原生样式，与设计语言脱节）；这里用 button + role="listbox" 完全接管
 * 视觉与键盘交互，弹层走 popover 设计语言（bg-popover / rounded-lg /
 * shadow-lg），出入场动画见 index.css 的 select-pop-panel。
 *
 * 兼容性约定：
 * - value 支持 string | number：内部用 String() 匹配，回传原始值，
 *   因此调用方可以继续用 v-model.number（字号下拉）而不丢类型；
 * - 未识别的 attrs（id / data-* / aria-label）整体透传到触发器 button，
 *   Label for= 仍然可用；
 * - 触发器尺寸与底色由调用方 class 覆盖（cn 内 twMerge 处理冲突），
 *   默认 h-9。
 */
defineOptions({ inheritAttrs: false });

const props = defineProps<{
  class?: HTMLAttributes["class"];
  options: Array<{ value: string | number; label: string }>;
  disabled?: boolean;
}>();

const model = defineModel<string | number | null>({ required: true });

const open = ref(false);
const activeIndex = ref(-1);
const triggerRef = ref<HTMLButtonElement | null>(null);
const listRef = ref<HTMLDivElement | null>(null);
const popId = `select-pop-${useId()}`;
const dropUp = ref(false);
const popStyle = ref<Record<string, string>>({});

const selectedIndex = computed(() =>
  props.options.findIndex((o) => String(o.value) === String(model.value ?? "")),
);
const selectedLabel = computed(() =>
  selectedIndex.value >= 0 ? props.options[selectedIndex.value].label : "",
);
/** 选中项归一化键（model 可能为 null，模板比较统一走它） */
const selectedKey = computed(() => String(model.value ?? ""));

/** 依据触发器位置计算弹层 fixed 定位：下方放不下且上方更宽裕时向上展开 */
function place() {
  const trigger = triggerRef.value;
  if (!trigger) return;
  const rect = trigger.getBoundingClientRect();
  const width = Math.max(rect.width, 200);
  const below = window.innerHeight - rect.bottom - 8;
  const above = rect.top - 8;
  dropUp.value = below < 160 && above > below;
  const maxHeight = Math.min(288, dropUp.value ? above : below);
  const left = Math.max(8, Math.min(rect.left, window.innerWidth - width - 8));
  popStyle.value = dropUp.value
    ? {
        left: `${left}px`,
        bottom: `${window.innerHeight - rect.top + 6}px`,
        width: `${width}px`,
        maxHeight: `${maxHeight}px`,
      }
    : {
        left: `${left}px`,
        top: `${rect.bottom + 6}px`,
        width: `${width}px`,
        maxHeight: `${maxHeight}px`,
      };
}

function openList() {
  if (props.disabled || !props.options.length) return;
  place();
  activeIndex.value = selectedIndex.value >= 0 ? selectedIndex.value : 0;
  open.value = true;
}

function close(refocus = false) {
  if (!open.value) return;
  open.value = false;
  if (refocus) triggerRef.value?.focus();
}

function toggle() {
  if (open.value) close();
  else openList();
}

function choose(option: { value: string | number; label: string }) {
  model.value = option.value;
  close(true);
}

/** 高亮项循环移动（↑↓），并把当前项滚进可视区 */
function move(delta: number) {
  const count = props.options.length;
  if (!count) return;
  activeIndex.value = (((activeIndex.value + delta) % count) + count) % count;
  void nextTick(() => {
    listRef.value?.children[activeIndex.value]?.scrollIntoView({
      block: "nearest",
    });
  });
}

/**
 * 键盘交互统一在 document 冒泡段处理（焦点可能落在触发器或弹层内）：
 * 关闭态只有事件来自触发器时才响应开启键；打开态处理移动/选择/关闭。
 */
function onDocKeydown(event: KeyboardEvent) {
  if (!open.value) {
    if (event.target !== triggerRef.value) return;
    if (["ArrowDown", "ArrowUp", "Enter", " "].includes(event.key)) {
      event.preventDefault();
      openList();
    }
    return;
  }
  switch (event.key) {
    case "ArrowDown":
      event.preventDefault();
      move(1);
      break;
    case "ArrowUp":
      event.preventDefault();
      move(-1);
      break;
    case "Home":
      event.preventDefault();
      activeIndex.value = 0;
      break;
    case "End":
      event.preventDefault();
      activeIndex.value = props.options.length - 1;
      break;
    case "Enter":
    case " ":
      event.preventDefault();
      if (activeIndex.value >= 0) choose(props.options[activeIndex.value]!);
      break;
    case "Escape":
      event.preventDefault();
      close(true);
      break;
    case "Tab":
      close();
      break;
  }
}

/** 外部 pointerdown（capture）关闭；触发器/弹层内部点击不算外部 */
function onDocPointerdown(event: PointerEvent) {
  const target = event.target as Node | null;
  if (!target) return;
  if (triggerRef.value?.contains(target)) return;
  if (listRef.value?.contains(target)) return;
  close();
}

/** 滚动/resize 时弹层跟随触发器重新定位（fixed 定位在滚动布局里会错
   位）；直接关闭会让滚动页面、拖弹层滚动条这些操作意外收起下拉。
   弹层内部自身滚动不重排（锚定几何不变）；rAF 节流合并同帧高频滚动。*/
let placeRaf = 0;
function onWinChange(event: Event) {
  // resize 派发到 window（非 Node）；scroll 才需要排除弹层内部滚动
  const isScroll = event.type === "scroll";
  if (isScroll && listRef.value?.contains(event.target as Node | null)) return;
  if (placeRaf) return;
  placeRaf = requestAnimationFrame(() => {
    placeRaf = 0;
    if (!open.value) return;
    place();
  });
}

/** 键盘监听常驻：关闭态也要响应触发器上的开启键（↓/Enter/空格）；
   pointerdown/resize/scroll 仅打开期间需要，随 open 挂卸 */
onMounted(() => {
  document.addEventListener("keydown", onDocKeydown);
});

onBeforeUnmount(() => {
  document.removeEventListener("keydown", onDocKeydown);
  if (placeRaf) {
    cancelAnimationFrame(placeRaf);
    placeRaf = 0;
  }
  if (open.value) {
    document.removeEventListener("pointerdown", onDocPointerdown, true);
    window.removeEventListener("resize", onWinChange);
    document.removeEventListener("scroll", onWinChange, true);
  }
});

watch(open, (value) => {
  if (value) {
    document.addEventListener("pointerdown", onDocPointerdown, true);
    window.addEventListener("resize", onWinChange);
    document.addEventListener("scroll", onWinChange, true);
  } else {
    document.removeEventListener("pointerdown", onDocPointerdown, true);
    window.removeEventListener("resize", onWinChange);
    document.removeEventListener("scroll", onWinChange, true);
  }
});

const triggerBase =
  "flex h-9 w-full cursor-pointer items-center justify-between gap-2 rounded-md border border-input bg-transparent px-3 text-left text-sm shadow-sm outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:cursor-not-allowed disabled:opacity-50";
const itemBase =
  "flex w-full cursor-pointer items-center gap-2 rounded-md px-2 py-1.5 text-left text-sm outline-none";
</script>

<template>
  <button
    v-bind="$attrs"
    ref="triggerRef"
    type="button"
    :disabled="props.disabled"
    :aria-expanded="open"
    aria-haspopup="listbox"
    :aria-activedescendant="
      open && activeIndex >= 0 ? `${popId}-${activeIndex}` : undefined
    "
    :class="cn(triggerBase, props.class)"
    @click="toggle"
  >
    <span class="min-w-0 flex-1 truncate text-left">
      {{ selectedLabel || "请选择" }}
    </span>
    <ChevronDown
      class="h-4 w-4 shrink-0 text-muted-foreground transition-transform duration-200"
      :class="open && 'rotate-180'"
      aria-hidden="true"
    />
  </button>
  <Teleport to="body">
    <div
      v-if="open"
      :id="popId"
      ref="listRef"
      role="listbox"
      data-select-pop
      :data-drop-up="dropUp || undefined"
      class="select-pop-panel fixed z-50 overflow-y-auto overscroll-contain rounded-lg border border-border/60 bg-popover p-1 text-popover-foreground shadow-lg"
      :style="popStyle"
    >
      <button
        v-for="(opt, i) in options"
        :id="`${popId}-${i}`"
        :key="opt.value"
        type="button"
        role="option"
        :aria-selected="String(opt.value) === selectedKey"
        :class="
          cn(
            itemBase,
            i === activeIndex && 'bg-accent text-accent-foreground',
            String(opt.value) === selectedKey && 'font-medium',
          )
        "
        @click="choose(opt)"
        @pointerenter="activeIndex = i"
      >
        <span class="min-w-0 flex-1 truncate" :title="opt.label">
          {{ opt.label }}
        </span>
        <Check
          v-if="String(opt.value) === selectedKey"
          class="h-4 w-4 shrink-0"
          aria-hidden="true"
        />
      </button>
    </div>
  </Teleport>
</template>
