// 初始首页只是产品壳层，不是真正编辑器。它先保证工程可运行，
// 后续再逐步接入 RAW、图层和反馈模块。
interface FeatureItem {
  title: string;
  description: string;
}

const V1_FEATURES: FeatureItem[] = [
  {
    title: '完整 RAW 工作流',
    description: 'RAW 导入、非破坏调整、项目保存和高质量导出是 V1 专业门槛。'
  },
  {
    title: '完整图层系统',
    description: '图片、调整、文字、形状、分组、蒙版和混合模式会作为核心底座。'
  },
  {
    title: '产品反馈入口',
    description: '帮助菜单将提供产品建议、Bug 和 RAW 兼容问题反馈入口。'
  }
];

@Entry
@Component
struct Index {
  @State private selectedFeature: string = V1_FEATURES[0].title;

  build() {
    Row() {
      Column({ space: 20 }) {
        Text('Lumen')
          .fontSize(40)
          .fontWeight(FontWeight.Bold)

        Text('鸿蒙 PC / Pad 原生轻专业图像编辑器')
          .fontSize(18)
          .fontColor('#52606D')

        Row({ space: 12 }) {
          Button('新建项目')
            .onClick(() => {
              // TODO: 接入项目管理后，在这里创建空白 Lumen 项目。
            })

          Button('导入 RAW')
            .onClick(() => {
              // TODO: 接入系统文件选择器和 RAW 引擎技术验证。
            })

          Button('产品反馈')
            .onClick(() => {
              // TODO: 打开帮助菜单中的产品反馈表单，并允许用户选择是否上传诊断日志。
            })
        }

        Column({ space: 12 }) {
          ForEach(V1_FEATURES, (item: FeatureItem) => {
            Column({ space: 6 }) {
              Text(item.title)
                .fontSize(18)
                .fontWeight(FontWeight.Medium)

              Text(item.description)
                .fontSize(14)
                .fontColor('#64748B')
            }
            .width('100%')
            .padding(16)
            .borderRadius(8)
            .backgroundColor(this.selectedFeature === item.title ? '#E8F4FF' : '#FFFFFF')
            .onClick(() => {
              this.selectedFeature = item.title;
            });
          }, (item: FeatureItem) => item.title)
        }
        .width('100%')
      }
      .width('70%')
      .padding(32)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F7F9')
    .justifyContent(FlexAlign.Center)
  }
}
