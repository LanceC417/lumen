import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

@Component
export struct LumenPrimaryButton {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop label: string = '';
  @Prop isEnabled: boolean = true;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(lumenText(this.label, this.language))
        .fontSize(this.language.startsWith('en') ? 12 : LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().accentText)
        .maxLines(2)
        .lineHeight(16)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 176 })
    }
    .enabled(this.isEnabled)
    .backgroundColor(this.tokens().accent)
    .height(48)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .constraintSize({ maxWidth: 220 })
    .accessibilityText(lumenText(this.label, this.language))
    .onClick(() => this.action())
  }
}

@Component
export struct LumenGhostButton {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop label: string = '';
  @Prop isEnabled: boolean = true;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(lumenText(this.label, this.language))
        .fontSize(this.language.startsWith('en') ? 12 : LUMEN_METRICS.fontMd)
        .fontColor(this.tokens().textPrimary)
        .maxLines(2)
        .lineHeight(16)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 156 })
    }
    .enabled(this.isEnabled)
    .backgroundColor(this.tokens().control)
    .height(48)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .constraintSize({ maxWidth: 200 })
    .accessibilityText(lumenText(this.label, this.language))
    .onClick(() => this.action())
  }
}

@Component
export struct LumenIconButton {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop iconName: string = '';
  @Prop isEnabled: boolean = true;
  @Prop accessibleLabel: string = '';
  @Prop hitSize: number = 48;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      LumenIcon({
        name: this.iconName,
        iconSize: LUMEN_METRICS.iconMd,
        color: this.isEnabled ? this.tokens().icon : this.tokens().textDisabled
      })
    }
    .enabled(this.isEnabled)
    .width(Math.max(44, this.hitSize))
    .height(Math.max(44, this.hitSize))
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(Color.Transparent)
    .accessibilityText(lumenText(this.accessibleLabel === '' ? this.iconName : this.accessibleLabel, this.language))
    .onClick(() => this.action())
  }
}

@Component
export struct LumenToolbarActionButton {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop iconName: string = '';
  @Prop label: string = '';
  @Prop primary: boolean = false;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 7 }) {
        LumenIcon({
          name: this.iconName,
          iconSize: 22,
          color: this.primary ? this.tokens().accentText : this.tokens().icon
        })
        Text(lumenText(this.label, this.language))
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.primary ? this.tokens().accentText : this.tokens().textPrimary)
      }
      .alignItems(VerticalAlign.Center)
    }
    .height(48)
    .padding({ left: 14, right: 14 })
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(this.primary ? this.tokens().accent : this.tokens().control)
    .onClick(() => this.action())
  }
}
