/**
 * MangaBridges 响应式断点工具
 * 判定宽屏形态的核心逻辑: 按屏幕长宽比(aspect ratio)切换
 *   - 宽 > 高 (横屏/平板横放) → 宽屏形态(平板分栏 UI)
 *   - 宽 <= 高 (竖屏/手机/折叠屏展开) → 窄屏形态(手机 UI)
 * 此方案修复了 PURA X 展开内屏误判为平板、MatePad 竖屏误判为平板的问题。
 */
import { deviceInfo } from '@kit.BasicServicesKit';

/** 窗口宽度(vp) */
export const WIN_WVP: string = 'winWidthVp';
/** 窗口高度(vp) */
export const WIN_HVP: string = 'winHeightVp';
/** 是否宽屏形态(折叠屏展开/平板/横屏) */
export const IS_WIDE: string = 'isWide';
/** 是否折叠设备已展开 */
export const FOLD_EXPANDED: string = 'foldExpanded';
/** 宽度断点字符串(供 GridRow/网格列数 使用) */
export const WIDTH_BP: string = 'widthBp';
/** 是否 PC(2in1) 设备 */
export const IS_PC: string = 'isPc';

/**
 * 顶部安全区（状态栏 / 挖孔）高度，单位 vp。
 *
 * 应用以 setWindowLayoutFullScreen(true) 全屏运行，页面从物理顶端 y=0 开始绘制，
 * 状态栏和挖孔会直接压住内容。这里存 EntryAbility 读到的真实高度，
 * 各页面用 safeTopVp() 取值做避让。
 */
export const SAFE_TOP_VP: string = 'safeTopVp';
/** 底部安全区（导航条 / 手势条）高度，单位 vp。 */
export const SAFE_BOTTOM_VP: string = 'safeBottomVp';

/**
 * 兜底值。
 *
 * 顶部 40 是历史上手工写死的值，在绝大多数直板机上够用；
 * 底部 28 是华为审核明确要求的最小避让值（小于 28vp 会被判未适配导航条）。
 */
export const SAFE_TOP_FALLBACK: number = 40;
export const SAFE_BOTTOM_FALLBACK: number = 28;

/** 初始化默认手机形态 */
export function initBreakpoints(): void {
  AppStorage.setOrCreate<number>(WIN_WVP, 390);
  AppStorage.setOrCreate<number>(WIN_HVP, 844);
  AppStorage.setOrCreate<boolean>(FOLD_EXPANDED, false);
  AppStorage.setOrCreate<string>(WIDTH_BP, 'md');
  AppStorage.setOrCreate<boolean>(IS_WIDE, false);
  AppStorage.setOrCreate<boolean>(IS_PC, isPcDevice());
  AppStorage.setOrCreate<number>(SAFE_TOP_VP, SAFE_TOP_FALLBACK);
  AppStorage.setOrCreate<number>(SAFE_BOTTOM_VP, SAFE_BOTTOM_FALLBACK);
}

/** 是否 PC(2in1) 设备 */
export function isPcDevice(): boolean {
  try {
    return deviceInfo.deviceType === '2in1';
  } catch (e) {
    return false;
  }
}

/**
 * 设置折叠设备是否展开(由 display.foldStatusChange 驱动)
 * 注意: 折叠状态仅作信息记录, 不再影响宽屏判定(改用长宽比)
 * @param expanded true=完全展开
 */
export function setFoldStatus(expanded: boolean): void {
  AppStorage.setOrCreate<boolean>(FOLD_EXPANDED, expanded);
}

/**
 * 更新窗口尺寸并重新计算宽屏态
 * @param wvp 窗口宽(vp)
 * @param hvp 窗口高(vp)
 */
export function updateWindowSize(wvp: number, hvp: number): void {
  const w = Math.max(1, wvp);
  const h = Math.max(1, hvp);
  AppStorage.setOrCreate<number>(WIN_WVP, Math.round(w));
  AppStorage.setOrCreate<number>(WIN_HVP, Math.round(h));
  // 横向宽度断点
  let bp: string;
  if (w < 320) { bp = 'sm'; }
  else if (w < 600) { bp = 'md'; }
  else if (w < 840) { bp = 'lg'; }
  else { bp = 'xl'; }
  AppStorage.setOrCreate<string>(WIDTH_BP, bp);
  recomputeWide();
}

/** 依据屏幕长宽比重算宽屏态: 宽>高 → 平板分栏, 宽<=高 → 手机形态 */
function recomputeWide(): void {
  const w = AppStorage.get<number>(WIN_WVP) ?? 390;
  const h = AppStorage.get<number>(WIN_HVP) ?? 844;
  const pc = AppStorage.get<boolean>(IS_PC) ?? false;
  // PC 端优先使用平板横屏布局(窗口比例不满足也保持分栏形态)
  const wide = pc || w > h;
  AppStorage.setOrCreate<boolean>(IS_WIDE, wide);
}

/** 快速读宽屏态 */
export function isWide(): boolean {
  return AppStorage.get<boolean>(IS_WIDE) ?? false;
}

/** 快速读宽度断点 */
export function widthBp(): string {
  return AppStorage.get<string>(WIDTH_BP) ?? 'md';
}

/**
 * 写入顶部安全区高度（vp）。
 *
 * ⚠️ 读到 0 时不写入 —— 系统在窗口刚创建时可能返回 0，
 * 若照写会导致整个界面顶到屏幕上沿（历史上踩过）。
 */
export function updateSafeTop(vp: number): void {
  const v = Number.isFinite(vp) ? vp : 0;
  if (v > 0) AppStorage.setOrCreate<number>(SAFE_TOP_VP, Math.round(v));
}

/** 写入底部安全区高度（vp）。同样忽略 0。 */
export function updateSafeBottom(vp: number): void {
  const v = Number.isFinite(vp) ? vp : 0;
  // 审核要求底部避让 ≥ 28vp，系统给的值更小时按 28 兜底
  if (v > 0) AppStorage.setOrCreate<number>(SAFE_BOTTOM_VP, Math.max(28, Math.round(v)));
}

/** 读顶部安全区（vp），读不到时用兜底值。 */
export function safeTopVp(): number {
  const v = AppStorage.get<number>(SAFE_TOP_VP);
  return typeof v === 'number' && v > 0 ? v : SAFE_TOP_FALLBACK;
}

/** 读底部安全区（vp），读不到时用兜底值。 */
export function safeBottomVp(): number {
  const v = AppStorage.get<number>(SAFE_BOTTOM_VP);
  return typeof v === 'number' && v > 0 ? v : SAFE_BOTTOM_FALLBACK;
}
