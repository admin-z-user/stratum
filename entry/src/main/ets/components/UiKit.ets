import { C, FS, R, fs, LH } from '../logic/Theme';

/**
 * 共用组件。六页共用同一套规格：
 * 按钮一律 48 高（小按钮 40）、直角、描边；可点文字上下留 14 的命中区（约 44vp）；
 * 状态用呼吸点 + 一行字说清楚，不让用户对着沉默的界面猜。
 */

@Component
struct VoiceWave {
  @Prop level: number = 0;
  @State private bars: number[] = [0,0,0,0,0,0,0];
  private timer: number = -1;

  aboutToAppear(): void {
    this.timer = setInterval(() => {
      this.bars = this.bars.slice(1).concat([this.level]);
    }, 75);
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
  }

  build() {
    Row({ space: 2 }) {
      ForEach([0,1,2,3,4,5,6], (i: number) => {
        Column()
          .width(2.5)
          .height(3 + this.bars[i])
          .borderRadius(2)
          .backgroundColor(C.AMBER)
          .animation({ duration: 85, curve: Curve.EaseOut })
      })
    }
    .height(20)
  }
}

/** 呼吸状态点 + 一行字：start 启动 / listen 在听 / think 在想 / judge 在判 / off 打字 / error 出错 */
@Component
export struct StatusPill {
  @Prop level: number = 0;
  @Prop state: string = 'off';
  @Prop text: string = '';
  @State private pulse: boolean = true;
  private tid: number = -1;

  aboutToAppear(): void {
    this.tid = setInterval(() => {
      this.pulse = !this.pulse;
    }, 700);
  }

  aboutToDisappear(): void {
    if (this.tid >= 0) {
      clearInterval(this.tid);
      this.tid = -1;
    }
  }

  private active(): boolean {
    return this.state === 'listen' || this.state === 'start'
      || this.state === 'judge' || this.state === 'think';
  }

  /** 圆点的填充色：非文本图形，按 3:1 判定，用原色 AMBER */
  private col(): string {
    if (this.state === 'error') {
      return C.V0;
    }
    if (this.state === 'listen' || this.state === 'judge') {
      return C.AMBER;
    }
    return C.DIM2;
  }

  /**
   * 文字的色：压在季节背景上，AMBER 只有 3.1:1 不过 AA，文字另走加深版；
   * 错误态同理走 V0_TX。圆点仍用原色（上面 col()），两个色差很小，视觉上还是一体的。
   */
  private colText(): string {
    if (this.state === 'error') {
      return C.V0_TX;
    }
    if (this.state === 'listen' || this.state === 'judge') {
      return C.AMBER_TX;
    }
    return C.DIM2;
  }

  build() {
    Row({ space: 7 }) {
      if (this.state === 'listen') {
        VoiceWave({ level: this.level })
      } else {
        Circle()
          .width(7)
          .height(7)
          .fill(this.col())
          .shadow({ radius: this.active() && this.pulse ? 10 : 0, color: '#FFEBAC4B' })
          .opacity(this.active() ? (this.pulse ? 1 : 0.28) : 0.85)
          .animation({ duration: 620, curve: Curve.EaseInOut })
      }
      Text(this.text)
        .fontSize(FS.CAP)
        .fontColor(this.colText())
        .lineHeight(fs(FS.CAP, LH.NOTE))
    }
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct ModeTabs {
  @Prop voice: boolean = true;
  onSwitch: (v: boolean) => void = (v: boolean) => {
  };

  @Builder Option(label: string, voice: boolean) {
    Text(label)
      .fontSize(FS.CAP)
      .fontColor(this.voice === voice ? C.TEXT : C.DIM)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .backgroundColor(this.voice === voice ? '#A8FFFDF5' : Color.Transparent)
      .borderRadius(8)
      .animation({ duration: 180, curve: Curve.EaseOut })
      .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
      .onClick(() => { this.onSwitch(voice); })
  }

  build() {
    Row() {
      this.Option('语音',true)
      this.Option('打字',false)
    }
    .padding(3)
    .backgroundColor('#1435422E')
    .borderRadius(11)
    .margin({ top: 4, bottom: 4 })
  }
}

/**
 * 答题框：多行。语音边说边把字落进来，手打也能改，回车即交。
 * 框里的字由 inner 管：外面（语音回调 / 换题清空）改了 text，watch 同步进来，
 * 不然单靠 Prop 传值，说了半天框还是空的。
 */
@Component
export struct AnswerInput {
  @Prop @Watch('syncOuter') text: string = '';
  @Prop placeholder: string = '';
  @Prop active: boolean = true;
  @Prop busy: boolean = false;
  /**
   * 输入框的最大高度。默认 112（两行半，练习页可传 128）；
   * 面试页通过 boxH 按作答栏余量定高，让多出来的空间落在能写字的地方。
   */
  @Prop boxMax: number = 112;
  /**
   * 输入框的固定高度（vp）。>0 时按这个高度定死（min=max），
   * 用来把作答栏多出来的空间真正吃进输入框里。
   * 0（默认）时维持原来的 48..boxMax 自适应，练习页不受影响。
   */
  @Prop boxH: number = 0;
  /**
   * 玻璃底：作答栏改成毛玻璃（见 Theme 的 SHEET）时，框和按钮要跟着换成半透明底，
   * 否则纯白块压在玻璃上，又是一块死白。默认 false —— 弹层等实色底上的用法不受影响。
   */
  @Prop glass: boolean = false;
  @State inner: string = '';
  /** 聚焦时描边加深：原来聚焦前后零差异，用户不知道光标在哪 */
  @State focused: boolean = false;
  onEdit: () => void = () => {};
  onChange: (v: string) => void = (v: string) => {
  };
  onSubmit: () => void = () => {
  };

  aboutToAppear(): void {
    this.inner = this.text;
  }

  /** 外面改了字：同步进框。同值不同步，免得手打时被自己回写打断 */
  syncOuter(): void {
    if (this.text !== this.inner) {
      this.inner = this.text;
    }
  }

  build() {
    Column({ space: 10 }) {
      TextArea({ text: this.inner, placeholder: this.placeholder })
        .width('100%')
        .constraintSize({
          minHeight: this.boxH > 0 ? this.boxH : 76,
          maxHeight: this.boxH > 0 ? this.boxH : this.boxMax
        })
        .fontSize(FS.BODY)
        .fontColor(C.TEXT)
        .placeholderColor(C.DIM2)
        .backgroundColor(this.glass ? C.FIELD : C.SURFACE)
        .borderRadius(R.M)
        .border({ width: this.focused ? 1.5 : 1, color: this.focused ? C.FOCUS : '#74FFFFFF', radius: R.M })
        .padding({ left: 12, right: 12, top: 12, bottom: 12 })
        .enterKeyType(EnterKeyType.Send)
        .enabled(this.active)
        .onFocus(() => {
          this.focused = true;
          this.onEdit();
        })
        .onBlur(() => {
          this.focused = false;
        })
        .onChange((v: string) => {
          this.inner = v;
          this.onChange(v);
        })
        .onSubmit(() => {
          this.onSubmit();
        })
      Row() {
        Button(this.busy ? '判定中…' : '提交回答')
          .type(ButtonType.Normal)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.975 })
          .width('100%')
          .constraintSize({ minHeight: 48 })
          .padding({ top: 10, bottom: 10 })
          .fontSize(FS.BODY)
          .fontColor('#FFF9E9')
          .backgroundColor(this.busy ? '#86735D' : '#704725')
          .borderRadius(R.M)
          // radius 必须写进 border()，否则描边按边框自己的默认 0 画，四角还是直角
          .border({ width: 1, color: '#90945E1D', radius: R.M })
          .enabled(this.active && !this.busy)
          .onClick(() => {
            this.onSubmit();
          })
      }
      .width('100%')
    }
    .width('100%')
  }
}

/**
 * 描边主按钮：warm=true 琥珀（主行动），false 灰（次行动）。
 * h 是「最小高度」不是定高 —— 系统字号放大到 200% 时按钮要跟着长高，
 * 原来写死 .height(this.h)，40/48 的框装不下 30px 的字，边框会把字切掉。
 * 上下 padding 取 10：正常字号下 21+20 < 40，高度仍由 h 决定，视觉零变化。
 */
@Component
export struct LineButton {
  @Prop forest: boolean = false;
  @Prop label: string = '';
  @Prop warm: boolean = true;
  @Prop h: number = 48;
  @Prop active: boolean = true;
  /** 圆角半径。默认 R.M（10，跟全站单行控件一致）；首页那两颗传更大的值 */
  @Prop radius: number = R.M;
  /**
   * 玻璃底：按钮压在毛玻璃作答栏上时换成半透明底（FIELD），
   * 否则纯白块压在玻璃上又是一块死白。默认 false —— 实色底上的按钮不受影响。
   */
  @Prop glass: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Button(this.label)
      // 同上：不设 Normal 类型，borderRadius(0) 无效，按钮会退成系统胶囊
      .type(ButtonType.Normal)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.975 })
      .width('100%')
      .constraintSize({ minHeight: this.h })
      .padding({ top: 10, bottom: 10, left: 16, right: 16 })
      .fontSize(FS.BODY)
      .fontColor(this.warm ? '#FFF9E9' : C.TEXT)
      .backdropBlur(this.forest ? 32 : 0)
      .backgroundColor(this.warm ? (this.forest ? '#E065401E' : '#704725') : (this.forest ? '#CCFFFDF0' : (this.glass ? C.FIELD : C.SURFACE)))
      .shadow({ radius: this.forest ? 12 : 0, color: '#2126361E', offsetY: 3 })
      // 【坑】radius 必须同时写进 .border() 里。ArkUI 的 Button 一旦调用 .border()，
      // 边框会按自己的 radius 画（默认 0），单独写的 .borderRadius() 只影响背景层 →
      // 结果背景圆了、描边仍是直角框，肉眼看就是直角。两处给同一个值才对齐。
      .borderRadius(this.radius)
      .border({ width: 1, color: this.forest ? '#86FFFAE5' : (this.warm ? C.AMBER : C.LINE2), radius: this.radius })
      .enabled(this.active)
      .onClick(() => {
        this.onTap();
      })
  }
}

/** 下划线文字按钮：上下 12 的命中区（约 44vp），够得着又不抢视觉。暖色走 AMBER_TX，灰底上过 AA */
@Component
export struct LinkText {
  @Prop label: string = '';
  @Prop warm: boolean = false;
  /** 破坏性动作（清空 / 删除）：走 DANGER，不再借用判定色或链接暖色 */
  @Prop danger: boolean = false;
  onTap: () => void = () => {
  };

  private col(): string {
    if (this.danger) {
      return C.DANGER;
    }
    return this.warm ? C.AMBER_TX : C.DIM;
  }

  build() {
    Text(this.label)
      .fontSize(FS.CAP)
      .fontColor(this.col())
      .decoration({ type: TextDecorationType.Underline, color: C.LINE2 })
      .constraintSize({ minHeight: 44 })
      .padding({ top: 12, bottom: 12, right: 12 })
      .onClick(() => {
        this.onTap();
      })
  }
}

/**
 * 顶栏的文字动作（返回 / 设置 / 结束）。
 * 原来各页都是一段 `Text` + padding：高度够 44 但宽度只有 36 左右，手指横向够不着。
 * 这里把命中区固定撑到 44×44。
 */
@Component
export struct TopAction {
  @Prop label: string = '';
  @Prop dim: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Row() {
      Text(this.label)
        .fontSize(FS.CAP)
        .fontColor(this.dim ? C.DIM2 : C.DIM)
    }
    .constraintSize({ minWidth: 44, minHeight: 44 })
    .padding({ left: 4, right: 4 })
    .justifyContent(FlexAlign.End)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}

/**
 * 弹层右上角的圆形 ×。
 *
 * 原来各弹层用下划线链接「关闭」：下划线是「跳转 / 次要动作」的语义，
 * 关弹层却是这一屏唯一的出口，而且一条下划线混在一堆小字里不好找。
 * 视觉是 26 的小圆（跟结果页那个「?」同一规格），命中区外扩到 44。
 */
@Component
export struct CloseDot {
  onTap: () => void = () => {
  };

  build() {
    Row() {
      Image($r('app.media.line_dismiss'))
        .width(28).height(28)
        .padding(6)
        .backgroundColor(C.FIELD)
        .borderRadius(14)
        .accessibilityText('关闭')
    }
    .constraintSize({ minWidth: 44, minHeight: 44 })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 小标签：离线判档 / AI 判定 / 没站住 这类状态记号 */
@Component
export struct Tag {
  @Prop label: string = '';
  @Prop warm: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Row() {
      Text(this.label)
        .fontSize(FS.MIN)
        .fontColor(this.warm ? C.AMBER_TX : C.DIM2)
        .padding({ left: 7, right: 7, top: 6, bottom: 6 })
        .borderRadius(R.S)
    }
    .height(44)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 居中弹层遮罩：点遮罩关，卡片自己吞点击 */
@Component
export struct MaskCard {
  onClose: () => void = () => {
  };
  @BuilderParam body: () => void = this.placeHolder;

  @Builder placeHolder() {
  }

  build() {
    Column() {
      this.body()
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    // 毛玻璃遮罩：背景模糊 + 薄薄一层墨色。
    // 浓度从 SCRIM 的 35% 降到 18%，否则玻璃被压黑、通透感全没。
    // 能看见效果的前提是背后有内容可透 —— 首页有季节视频，其它页只有纸面灰，会淡很多。
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .backdropBlur(26)
    .backgroundColor(C.SCRIM_SOFT)
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 }))
      .animation({ duration: 320, curve: Curve.EaseOut }))
    .onClick(() => {
      this.onClose();
    })
  }
}

/** 底部弹层遮罩：同上，只是卡片贴底 */
@Component
export struct SheetMask {
  onClose: () => void = () => {
  };
  @BuilderParam body: () => void = this.placeHolder;

  @Builder placeHolder() {
  }

  build() {
    Column() {
      this.body()
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .backdropBlur(26)
    .backgroundColor(C.SCRIM_SOFT)
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 }))
      .animation({ duration: 320, curve: Curve.EaseOut }))
    .onClick(() => {
      this.onClose();
    })
  }
}

/** 单行输入（设置页用）：与答题框同一规格，聚焦时描边加深 */
@Component
export struct LineInput {
  @Prop text: string = '';
  @Prop placeholder: string = '';
  @Prop secret: boolean = false;
  @State focused: boolean = false;
  onChange: (v: string) => void = (v: string) => {
  };

  build() {
    TextInput({ text: this.text, placeholder: this.placeholder })
      .constraintSize({ minHeight: 46 })
      .fontSize(FS.SUB)
      .fontColor(C.TEXT)
      .placeholderColor(C.DIM2)
      .backgroundColor(C.FIELD)
      .borderRadius(R.M)
      .border({ width: this.focused ? 1.5 : 1, color: this.focused ? C.FOCUS : '#74FFFFFF', radius: R.M })
      .padding({ left: 12, top: 10, bottom: 10 })
      .type(this.secret ? InputType.Password : InputType.Normal)
      .onFocus(() => {
        this.focused = true;
      })
      .onBlur(() => {
        this.focused = false;
      })
      .onChange((v: string) => {
        this.onChange(v);
      })
  }
}
