import { FeedbackAttachmentUpload, FeedbackType } from '../contracts/LumenContracts';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

interface FeedbackTypeOption {
  value: FeedbackType;
  label: string;
}

const FEEDBACK_TYPE_OPTIONS: FeedbackTypeOption[] = [
  { value: 'bug', label: '问题' },
  { value: 'suggestion', label: '产品建议' },
  { value: 'rawCompatibility', label: 'RAW 兼容' },
  { value: 'importExport', label: '导入导出' },
  { value: 'subscription', label: '订阅' },
  { value: 'crash', label: '崩溃' },
  { value: 'other', label: '其他' }
];

/**
 * 全局产品反馈表单。
 *
 * 组件只收集输入并发出动作，不直接访问网络、文件选择器或截图 API。离线队列、附件
 * 校验和诊断脱敏仍由服务层负责，因此新人修改表单排版不会破坏提交可靠性。
 */
@Component
export struct LumenFeedbackDialog {
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 540;
  @Prop feedbackType: FeedbackType = 'bug';
  @Prop titleText: string = '';
  @Prop descriptionText: string = '';
  @Prop contactText: string = '';
  @Prop submitMessage: string = '';
  @Prop includeDiagnostics: boolean = false;
  @Prop attachmentBusy: boolean = false;
  @Prop attachments: FeedbackAttachmentUpload[] = [];
  @Prop pendingCount: number = 0;
  @Prop outboxBusy: boolean = false;
  @Prop canSubmit: boolean = false;
  onClose: () => void = () => {};
  onTypeChange: (value: FeedbackType) => void = (_value: FeedbackType) => {};
  onTitleChange: (value: string) => void = (_value: string) => {};
  onDescriptionChange: (value: string) => void = (_value: string) => {};
  onContactChange: (value: string) => void = (_value: string) => {};
  onToggleDiagnostics: () => void = () => {};
  onCaptureScreenshot: () => void = () => {};
  onPickImages: () => void = () => {};
  onRemoveAttachment: (clientAttachmentId: string) => void = (_id: string) => {};
  onFlushOutbox: () => void = () => {};
  onSubmit: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private attachmentKindLabel(attachment: FeedbackAttachmentUpload): string {
    if (attachment.kind === 'screenshot') {
      return '应用截图';
    }
    if (attachment.kind === 'diagnostic') {
      return '诊断摘要';
    }
    return '补充图片';
  }

  private byteSize(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  @Builder
  private typeOptions() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(FEEDBACK_TYPE_OPTIONS, (item: FeedbackTypeOption) => {
        Button(item.label)
          .height(32)
          .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd })
          .fontSize(LUMEN_METRICS.fontSm)
          .backgroundColor(this.feedbackType === item.value
            ? this.tokens().controlActive : this.tokens().control)
          .fontColor(this.feedbackType === item.value
            ? this.tokens().accentText : this.tokens().textPrimary)
          .borderRadius(LUMEN_METRICS.radiusPill)
          .margin({ right: LUMEN_METRICS.spaceXs, bottom: LUMEN_METRICS.spaceXs })
          .onClick(() => this.onTypeChange(item.value))
      }, (item: FeedbackTypeOption) => item.value)
    }
    .width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => this.onClose())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('产品反馈')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            if (this.submitMessage !== '') {
              Text(this.submitMessage)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.submitMessage.includes('失败') || this.submitMessage.includes('无法')
                  ? this.tokens().danger : this.tokens().textTertiary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Button('关闭')
            .height(36)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.tokens().control)
            .onClick(() => this.onClose())
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Column({ space: LUMEN_METRICS.spaceMd }) {
          this.typeOptions()
          TextInput({ placeholder: '反馈标题', text: this.titleText })
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => this.onTitleChange(value))
          TextArea({ placeholder: '请描述遇到的问题或产品建议', text: this.descriptionText })
            .height(104)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => this.onDescriptionChange(value))
          TextInput({ placeholder: '联系方式（可选）', text: this.contactText })
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => this.onContactChange(value))

          Row({ space: 8 }) {
            Button(this.includeDiagnostics ? '✓ 附加诊断摘要' : '附加诊断摘要')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.includeDiagnostics ? this.tokens().accentText : this.tokens().textSecondary)
              .backgroundColor(this.includeDiagnostics ? this.tokens().accent : this.tokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .onClick(() => this.onToggleDiagnostics())
            Button(this.attachmentBusy ? '处理中' : '截取当前界面')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary)
              .backgroundColor(this.tokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .enabled(!this.attachmentBusy)
              .onClick(() => this.onCaptureScreenshot())
            Button('选择图片')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary)
              .backgroundColor(this.tokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .enabled(!this.attachmentBusy)
              .onClick(() => this.onPickImages())
          }
          .width('100%')

          if (this.attachments.length > 0) {
            Column({ space: 6 }) {
              ForEach(this.attachments, (attachment: FeedbackAttachmentUpload) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(`${this.attachmentKindLabel(attachment)} · ${attachment.fileName}`)
                      .width('100%')
                      .fontSize(LUMEN_METRICS.fontXs)
                      .fontColor(this.tokens().textSecondary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.byteSize(attachment.byteLength))
                      .fontSize(LUMEN_METRICS.fontXs)
                      .fontColor(this.tokens().textTertiary)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Button('删除')
                    .height(30)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().danger)
                    .backgroundColor(this.tokens().control)
                    .borderRadius(LUMEN_METRICS.radiusSm)
                    .onClick(() => this.onRemoveAttachment(attachment.clientAttachmentId))
                }
                .width('100%')
                .padding({ left: 10, right: 8, top: 6, bottom: 6 })
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.tokens().panelStrong)
              }, (attachment: FeedbackAttachmentUpload) => attachment.clientAttachmentId)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.pendingCount > 0) {
            Row({ space: 8 }) {
              Text(`${this.pendingCount} 条反馈保存在本机，联网后会自动重发`)
                .layoutWeight(1)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
              Button(this.outboxBusy ? '重发中' : '立即重发')
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textPrimary)
                .backgroundColor(this.tokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .enabled(!this.outboxBusy)
                .onClick(() => this.onFlushOutbox())
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding(20)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button('取消')
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onClose())
          Button('提交反馈')
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .enabled(this.canSubmit)
            .onClick(() => this.onSubmit())
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width(this.modalWidth)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }
}
