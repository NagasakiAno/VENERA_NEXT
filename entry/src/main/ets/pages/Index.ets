/**
 * MangaBridges 导航路由原型
 * 形态选择由 OH_DisplayManager(display 折叠状态) 驱动:
 *   - 竖屏(折叠态/手机): Navigation + TitleBarStyleOptions, 标题栏承载 TAB(书架/发现/设置)
 *   - 横屏(折叠展开/平板): 左侧圆角矩形底框 sidebar, 内含导航按钮
 * 后续再逐页实现内容。
 */
import { BookshelfPage } from './shelf/BookshelfPage';
import { DiscoveryPage } from './discovery/DiscoveryPage';
import { SettingsPage } from './settings/SettingsPage';
import { SearchPage } from './search/SearchPage';
import { DetailPanel } from './comic/DetailPanel';
import { ComicDetailSheet } from './comic/ComicDetailSheet';
import { ReaderPage } from './comic/ReaderPage';
import { ReaderSession } from './comic/ReaderSession';
import { promptAction, uiMaterial } from '@kit.ArkUI';
import { ShelfItem, ShelfSourceType } from '../model/ShelfItem';
import { ReaderChapter } from '../model/ReaderModel';
import { ensureBookData } from '../utils/FileImporter';
import { PRIMARY, GRAY_500, GRAY_900, CARD, BG, FS_SMALL, RADIUS_LG, GRAY_100 } from '../utils/Design';
import { SAFE_TOP_VP, SAFE_BOTTOM_VP, IS_WIDE, WIDTH_BP, WIN_WVP, WIN_HVP, IS_PC } from '../utils/Breakpoints';
import { HdsTabs, HdsTabsController, hdsMaterial } from '@kit.UIDesignKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { comicSourceManager } from '../model/ComicSource';
import { ComicSourceMeta } from '../model/sources/ComicSourceMeta';

@Entry
@Component
struct Index {
  @StorageProp(IS_WIDE) isWide: boolean = false;
  @StorageProp(WIN_WVP) winWvp: number = 390;
  @StorageProp(WIN_HVP) winHvp: number = 844;
  @StorageProp(IS_PC) isPc: boolean = false;
  /** 顶部安全区(vp)：状态栏/挖孔高度，全屏模式下用于下移内容 */
  @StorageProp(SAFE_TOP_VP) safeTopVp: number = 40;
  /** 底部安全区(vp)：导航条/手势条高度 */
  @StorageProp(SAFE_BOTTOM_VP) safeBottomVp: number = 28;
  @StorageProp(WIDTH_BP) widthBp: string = 'md';
  @State currentIndex: number = 0;
  private tabs: string[] = ['书架', '发现', '设置'];
  @State showSearch: boolean = false;
  // 详情面板状态
  @State detailItemId: string = '';
  @State showDetail: boolean = false;
  // 在线漫画详情(ComicDetailSheet): 发现/搜索冒泡到窗口根层呈现
  @State webDetailVisible: boolean = false;
  @State webDetailSourceKey: string = '';
  @State webDetailSourceName: string = '';
  @State webDetailComicId: string = '';
  // 全局阅读器: 由 ReaderSession.publish 发布, 窗口根层统一挂载(保证全屏)
  @StorageLink('globalReaderVisible') readerVisible: boolean = false;
  @StorageLink('globalReaderSession') readerSession: ReaderSession = new ReaderSession();

  // ===== 启动品牌页(与系统启动窗无缝衔接) =====
  @State splashGone: boolean = false;
  @State splashOpacity: number = 1;
  @State splashLogoScale: number = 0.82;
  @State splashLogoOpacity: number = 0;
  @State splashBrandOpacity: number = 0;
  @State splashBrandY: number = 12;
  @State splashLoaderOpacity: number = 0;
  private splashTimers: number[] = [];

  tabSymbol(index: number): Resource {
    if (index === 0) { return $r('sys.symbol.square_grid_2x2'); }
    if (index === 1) { return $r('sys.symbol.magnifyingglass'); }
    return $r('sys.symbol.gearshape');
  }

  // ===== 启动品牌页编排: logo 弹入 -> 品牌字上浮 -> 加载点淡入 -> 整体淡出 =====
  aboutToAppear(): void {
    // logo 弹入(400ms EaseOut)
    animateTo({ duration: 400, curve: Curve.EaseOut }, () => {
      this.splashLogoScale = 1;
      this.splashLogoOpacity = 1;
    });
    // 品牌字上浮(延迟 150ms)
    this.splashTimers.push(setTimeout(() => {
      animateTo({ duration: 350, curve: Curve.EaseOut }, () => {
        this.splashBrandOpacity = 1;
        this.splashBrandY = 0;
      });
    }, 150));
    // 加载点淡入(延迟 300ms)
    this.splashTimers.push(setTimeout(() => {
      animateTo({ duration: 300, curve: Curve.EaseOut }, () => {
        this.splashLoaderOpacity = 1;
      });
    }, 300));
    // 整体淡出(1.5s 后), 释放定时器
    this.splashTimers.push(setTimeout(() => {
      animateTo({
        duration: 350, curve: Curve.EaseOut,
        onFinish: () => { this.splashGone = true; }
      }, () => {
        this.splashOpacity = 0;
      });
    }, 1500));
  }

  aboutToDisappear(): void {
    this.splashTimers.forEach((t: number) => clearTimeout(t));
    this.splashTimers = [];
  }

  // ===== 详情面板控制 =====
  openDetail(item: ShelfItem): void {
    this.detailItemId = item.id;
    this.showDetail = true;
  }

  closeDetail(): void {
    this.showDetail = false;
  }

  // ===== 在线漫画详情控制(ComicDetailSheet) =====
  openWebComic(sourceKey: string, sourceName: string, comicId: string): void {
    this.webDetailSourceKey = sourceKey;
    this.webDetailSourceName = sourceName;
    this.webDetailComicId = comicId;
    this.webDetailVisible = true;
  }

  closeWebComic(): void {
    this.webDetailVisible = false;
  }

  /** 关闭全局阅读器(替换空会话 + 隐藏 + 通知回调释放资源) */
  closeReader(): void {
    const s = this.readerSession;
    this.readerSession = new ReaderSession();
    ReaderSession.hide();
    s.onClose();
  }

  /**
   * 系统返回事件(滑动返回/返回键)统一拦截:
   * 优先关闭窗口根层覆盖层(阅读器 > 在线详情 > 详情面板 > 搜索),
   * 全部关闭后才走系统默认行为(桌面), 保证滑动返回能逐级返回。
   */
  onBackPress(): boolean {
    if (this.readerVisible) {
      this.closeReader();
      return true;
    }
    if (this.webDetailVisible) {
      this.closeWebComic();
      return true;
    }
    if (this.showDetail) {
      this.closeDetail();
      return true;
    }
    if (this.showSearch) {
      this.showSearch = false;
      return true;
    }
    return false;
  }

  async onStartRead(item: ShelfItem, chapter: number): Promise<void> {
    // WEB 收藏条目: 章节阅读需联网加载, 请从发现/搜索的 ComicDetailSheet 进入
    if (item.sourceType === ShelfSourceType.WEB) {
      promptAction.showToast({ message: '网络漫画请从发现/搜索页进入阅读' });
      return;
    }
    // 本地导入书: 惰性解析章节(持久化恢复后 bookData 为空)
    hilog.info(0, 'Index', 'onStartRead id=%{public}s fmt=%{public}s sandbox=%{public}s',
      item.id, item.fileFormat, item.sandboxPath);
    await ensureBookData(item);
    const ext = resolveReaderChapter(item, chapter);
    hilog.info(0, 'Index', 'onStartRead chapter null=%{public}s pages=%{public}d',
      (ext === null) ? 'y' : 'n',
      ext !== null ? ext.pages.length : 0);
    this.showDetail = false;
    // 发布到全局阅读器(Index 窗口根层挂载, 保证全屏)
    const s = new ReaderSession();
    s.chapter = ext;
    ReaderSession.publish(s);
  }

  /** 详情面板——横屏右侧覆盖层(滑入) */
  @Builder
  landscapeDetailSheet() {
    Column() {
      // 顶部拖拽条
      Row() {
        Column().width(36).height(4).borderRadius(2).backgroundColor(GRAY_100)
      }.width('100%').height(20).justifyContent(FlexAlign.Center)

      DetailPanel({
        itemId: this.detailItemId,
        onStartRead: (it: ShelfItem, ch: number): void => {
          this.onStartRead(it, ch);
        },
        onBack: (): void => this.closeDetail()
      })
      .width('100%').layoutWeight(1)
    }
    .width(360).height('100%').backgroundColor(BG)
    .borderRadius({ topLeft: 20, bottomLeft: 20 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 360 }))
      .animation({ duration: 280, curve: Curve.EaseOut }))
  }

  /** 详情面板——竖屏底部半模态 */
  @Builder
  portraitDetailSheet() {
    Column() {
      Row() {
        Column().width(36).height(4).borderRadius(2).backgroundColor(GRAY_100)
      }.width('100%').height(20).justifyContent(FlexAlign.Center)

      DetailPanel({
        itemId: this.detailItemId,
        onStartRead: (it: ShelfItem, ch: number): void => {
          this.onStartRead(it, ch);
        },
        onBack: (): void => this.closeDetail()
      })
      .width('100%').layoutWeight(1)
    }
    .width('100%').backgroundColor(BG)
  }

  // ===== 竖屏: HdsTabs 底部悬浮光感页签 =====
  private tabsController: HdsTabsController = new HdsTabsController();

  @Builder
  hdsTab(index: number, label: string, symbol: Resource) {
    Column() {
      SymbolGlyph(symbol).fontSize(24).fontColor([index === this.currentIndex ? PRIMARY : GRAY_500])
      Text(label)
        .fontSize(11)
        .fontWeight(index === this.currentIndex ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(index === this.currentIndex ? PRIMARY : GRAY_500)
        .margin({ top: 2 })
    }
    .width('100%').justifyContent(FlexAlign.Center)
  }

  @Builder
  portraitFrame() {
    HdsTabs({ controller: this.tabsController }) {
      TabContent() {
        BookshelfPage({
          onOpenDetail: (it: ShelfItem): void => this.openDetail(it),
          onOpenWebFavorite: (sk: string, cid: string): void => {
            const meta: ComicSourceMeta | null = comicSourceManager.findJsSource(sk);
            this.openWebComic(sk, meta !== null ? meta.name : sk, cid);
          }
        })
      }.tabBar(this.hdsTab(0, '书架', $r('sys.symbol.square_grid_2x2')))

      TabContent() {
        DiscoveryPage({
          onOpenSearch: (): void => { this.showSearch = true; },
          onOpenComic: (sk: string, sn: string, id: string): void => this.openWebComic(sk, sn, id)
        })
      }.tabBar(this.hdsTab(1, '发现', $r('sys.symbol.magnifyingglass')))

      TabContent() {
        SettingsPage()
      }.tabBar(this.hdsTab(2, '设置', $r('sys.symbol.gearshape')))
    }
    .vertical(false)
    .barPosition(BarPosition.End)
    .barOverlap(true)
    .onChange((index: number) => { this.currentIndex = index; })
    // 底部悬浮 + 沉浸光感材质
    .barFloatingStyle({
      /*
       * 底部悬浮页签的抬升量。
       *
       * 原来写死 12vp —— 这在直板机上会压进导航条/手势条，
       * 华为审核明确要求底部控件抬高避让「不小于 28vp」。
       * 这里取系统真实值，且硬性不低于 28vp。
       */
      barBottomMargin: Math.max(28, this.safeBottomVp),
      gradientMask: { maskColor: '#66F1F3F5', maskHeight: 48 },
      systemMaterialEffect: {
        materialType: hdsMaterial.MaterialType.IMMERSIVE,
        materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
      }
    })
    .width('100%').height('100%')
    // 竖屏: 详情使用底部半模态 bindSheet
    .bindSheet(this.showDetail, this.portraitDetailSheet(), {
      height: 560,
      dragBar: false,
      backgroundColor: Color.Transparent,
      showClose: false,
      // 弹窗类组件属于沉浸光感的生效范围(与 Search/Bookshelf 弹层一致)
      systemMaterial: new uiMaterial.ImmersiveMaterial({}),
      onDisappear: (): void => { this.showDetail = false; }
    })
  }

  // ===== 横屏: sidebar 滑动高亮胶囊 =====
  private readonly sideItemHeight: number = 64;
  private readonly sideItemGap: number = 8;
  // 滑块纵向偏移(vp), 随选中项滑动
  @State slideOffset: number = 0;

  /** 第 index 项滑块的纵向偏移 */
  private pillOffset(index: number): number {
    return index * (this.sideItemHeight + this.sideItemGap);
  }

  @Builder
  sideItem(index: number, label: string) {
    Column({ space: 4 }) {
      SymbolGlyph(this.tabSymbol(index))
        .fontSize(22)
        .fontColor([index === this.currentIndex ? CARD : GRAY_500])
      Text(label)
        .fontSize(11)
        .fontColor(index === this.currentIndex ? CARD : GRAY_500)
        .fontWeight(index === this.currentIndex ? FontWeight.Bold : FontWeight.Normal)

    }
    .width('100%').height(this.sideItemHeight).justifyContent(FlexAlign.Center)
    .margin({ bottom: this.sideItemGap })
    .onClick(() => {
      // 平滑滑动高亮胶囊到当前项
      animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
        this.currentIndex = index;
        this.slideOffset = this.pillOffset(index);
      });
    })
  }

  // ===== 横屏: 圆角矩形底框 sidebar(半透明模糊 + 滑动胶囊) =====
  @Builder
  landslidePill() {
    Column()
      .width(56).height(this.sideItemHeight)
      .borderRadius(16)
      .backgroundColor(PRIMARY)
      .shadow({ radius: 6, color: '#33145CDE', offsetY: 2 })
      // 随 slideOffset 滑动
      .position({ x: 8, y: this.slideOffset })
  }

  // ===== 横屏: 右侧内容 =====
  @Builder
  wideContent() {
    Column() {
      if (this.currentIndex === 0) {
        BookshelfPage({
          onOpenDetail: (it: ShelfItem): void => this.openDetail(it),
          onOpenWebFavorite: (sk: string, cid: string): void => {
            const meta: ComicSourceMeta | null = comicSourceManager.findJsSource(sk);
            this.openWebComic(sk, meta !== null ? meta.name : sk, cid);
          }
        })
          .transition(TransitionEffect.OPACITY
            .combine(TransitionEffect.translate({ y: 16 }))
            .animation({ duration: 260, curve: Curve.EaseOut }))
      } else if (this.currentIndex === 1) {
        DiscoveryPage({
          onOpenSearch: (): void => { this.showSearch = true; },
          onOpenComic: (sk: string, sn: string, id: string): void => this.openWebComic(sk, sn, id)
        })
          .transition(TransitionEffect.OPACITY
            .combine(TransitionEffect.translate({ y: 16 }))
            .animation({ duration: 260, curve: Curve.EaseOut }))
      } else {
        SettingsPage()
          .transition(TransitionEffect.OPACITY
            .combine(TransitionEffect.translate({ y: 16 }))
            .animation({ duration: 260, curve: Curve.EaseOut }))
      }
    }
    .width('100%').height('100%')
    .constraintSize({ maxWidth: this.isPc ? 99999 : 1080 })
    .layoutWeight(1)
  }

  // ===== 横屏: 圆角矩形底框 sidebar =====
  @Builder
  landscapeFrame() {
    Row() {
      // 圆角矩形底框侧边导航(半透明模糊材质)
      Column() {
        // Logo(应用 LOGO 图, 裁成圆形, 与原 V 字圆底一致)
        Image($r('app.media.app_logo'))
          .width(44).height(44)
          .borderRadius(22)
          .objectFit(ImageFit.Cover)
          .margin({ top: 20, bottom: 16 })

        // 按钮区 + 滑动高亮胶囊
        Stack({ alignContent: Alignment.TopStart }) {
          // 背景层: 滑动高亮胶囊(在下层, 不遮挡按钮内容)
          this.landslidePill()

          // 前景层: 三个导航按钮(竖向)
          Column() {
            ForEach(this.tabs, (t: string, idx: number) => { this.sideItem(idx, t) }, (t: string) => t)
          }.width('100%')
        }
        .width('100%').height(this.tabs.length * (this.sideItemHeight + this.sideItemGap))
      }
      .width(72).height('88%').borderRadius(24)
      // 半透明模糊材质底框
      .backgroundColor('#B3FFFFFF')
      .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
      .clip(true)
      .margin({ left: 16, top: 24, bottom: 24 }).alignItems(HorizontalAlign.Center)

      // 内容
      this.wideContent()
    }
    .width('100%').height('100%')
  }

  /** 启动品牌页: 与系统启动窗同底色无缝衔接, logo 弹入 + 品牌字上浮 + 加载点 */
  @Builder
  splashOverlay() {
    Column({ space: 20 }) {
      // LOGO(应用 LOGO 图, 圆角容器 + 柔和投影)
      Image($r('app.media.app_logo'))
        .width(96).height(96)
        .borderRadius(24)
        .objectFit(ImageFit.Cover)
        .shadow({ radius: 24, color: '#1A145CDE', offsetY: 8 })
        .scale({ x: this.splashLogoScale, y: this.splashLogoScale })
        .opacity(this.splashLogoOpacity)
        .animation({ duration: 400, curve: Curve.EaseOut })

      // 品牌字
      Text('MANGABRIDGES')
        .fontSize(22).fontWeight(FontWeight.Bold)
        .fontColor(GRAY_900)
        .letterSpacing(3)
        .opacity(this.splashBrandOpacity)
        .translate({ y: this.splashBrandY })
        .animation({ duration: 350, curve: Curve.EaseOut })

      // 加载点
      LoadingProgress()
        .width(22).height(22)
        .color(PRIMARY)
        .opacity(this.splashLoaderOpacity)
        .animation({ duration: 300, curve: Curve.EaseOut })
    }
    .width('100%').height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#F1F3F5')
    .opacity(this.splashOpacity)
    .animation({ duration: 350, curve: Curve.EaseOut })
  }

  /**
   * PC 端整体等比缩放: 平板布局按窗口尺寸设计, 全屏后窗口变大, 内容如果仍按固定 vp 排版会显得很小。
   * 这里以内层容器 winW/scale × winH/scale 布局, 再整体 scale 放大, 实现等比例自适应。
   */
  private uiScale(): number {
    if (!this.isPc) {
      return 1;
    }
    const w = Math.max(1, this.winWvp);
    const h = Math.max(1, this.winHvp);
    const s = Math.min(w / 1180, h / 760);
    return Math.max(1, Math.min(1.8, s));
  }

  /** 内层布局宽(vp) */
  private layoutW(): number {
    return Math.max(1, this.winWvp) / this.uiScale();
  }

  /** 内层布局高(vp) */
  private layoutH(): number {
    return Math.max(1, this.winHvp) / this.uiScale();
  }


  build() {
    Stack() {
      // 内层: 以 layoutW × layoutH 的 vp 尺寸布局(PC 全屏时小于窗口), 再整体 scale 到窗口大小
      Stack() {
            // 页面内容层: 整体下移 40 避免入侵状态栏
            Stack() {
              if (this.isWide) {
                this.landscapeFrame()
              } else {
                this.portraitFrame()
              }
      
              // 横屏: 右侧详情覆盖层(带遮罩)
              if (this.isWide && this.showDetail) {
                Row() {
                  // 半透明遮罩(点击关闭)
                  Column().width('100%').height('100%').backgroundColor('#40000000').layoutWeight(1)
                    .onClick(() => { this.closeDetail(); })
                  // 右侧详情面板
                  this.landscapeDetailSheet()
                }
                .width('100%').height('100%').alignItems(VerticalAlign.Top)
              }
            }
            .width('100%').height('100%')
            /*
             * 全屏模式下页面从 y=0 开始，这里用系统读到的真实状态栏/挖孔高度下移。
             * 原来写死 40vp，在挖孔屏（如 Pura 80 Pro+）上不够，会压住顶部文字。
             */
            .padding({ top: this.safeTopVp })
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      
            // 搜索覆盖层: 不参与上面的状态栏下移, 以便顶栏材质铺满到屏幕顶端
            if (this.showSearch) {
              SearchPage({
                onClose: (): void => { this.showSearch = false; },
                onOpenComic: (sk: string, sn: string, id: string): void => this.openWebComic(sk, sn, id)
              })
                .width('100%').height('100%')
            }
      
            // 在线漫画详情(ComicDetailSheet): 层级在搜索之上、阅读器之下
            ComicDetailSheet({
              visible: this.webDetailVisible,
              sourceKey: this.webDetailSourceKey,
              sourceName: this.webDetailSourceName,
              comicId: this.webDetailComicId,
              onClose: (): void => this.closeWebComic()
            })
      
            // 全局阅读器: 窗口根层挂载(最高层), 覆盖整个窗口(含 sidebar/页签/状态栏区域)
            if (this.readerVisible) {
              ReaderPage({
                chapterId: 1,
                externalChapter: this.readerSession.chapter,
                hasPrevChapter: this.readerSession.hasPrev,
                hasNextChapter: this.readerSession.hasNext,
                remoteLoader: this.readerSession.loader,
                onSwitchChapter: this.readerSession.switcher,
                onProgress: this.readerSession.onProgress,
                initialPage: this.readerSession.startPage,
                onBack: (): void => this.closeReader()
              })
              .width('100%').height('100%')
            }
      
            // 启动品牌页(最顶层, 1.5s 后自动淡出)
            if (!this.splashGone) {
              this.splashOverlay()
            }
      }
      .width(this.layoutW())
      .height(this.layoutH())
      .scale({ x: this.uiScale(), y: this.uiScale() })
    }
    .width('100%').height('100%').backgroundColor(BG)
    .alignContent(Alignment.Center)
  }
}

/** 从书架条目解析出待阅读章节(本地导入书 bookData; demo 返回 null 走阅读器 demo) */
function resolveReaderChapter(item: ShelfItem, chapterIndex: number): ReaderChapter | null {
  if (item === null || item.bookData === null || item.bookData.length === 0) {
    return null;
  }
  const idx = Math.max(0, Math.min(chapterIndex, item.bookData.length - 1));
  return item.bookData[idx];
}