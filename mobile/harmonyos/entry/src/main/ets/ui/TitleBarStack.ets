import { ComponentContent } from '@kit.ArkUI';
import { HdsNavigationTitleBarOptions } from '@kit.UIDesignKit';

// Custom content layered over the HDS title bar's own row (the back button,
// the title and the menu), from TitleBarContentOptions.stackBuilderComponent.
// Same rules as TitleBarSlot: a ComponentContent from a wrapped global
// builder, one per title bar in a plain field, following state through the
// @Observed object it is given, disposed of when the page goes.
export class TitleBarStack<T extends Object> {
  readonly content: ComponentContent<T>;

  constructor(uiContext: UIContext, builder: WrappedBuilder<[T]>, params: T) {
    this.content = new ComponentContent<T>(uiContext, builder, params);
  }

  // A ComponentContent does not follow a light/dark switch by itself.
  updateConfiguration(): void {
    if (!this.content.isDisposed()) {
      this.content.updateConfiguration();
    }
  }

  dispose(): void {
    if (!this.content.isDisposed()) {
      this.content.dispose();
    }
  }
}

export function withStack<T extends Object>(options: HdsNavigationTitleBarOptions,
  stack: TitleBarStack<T>): HdsNavigationTitleBarOptions {
  if (options.content !== undefined) {
    options.content.stackBuilderComponent = stack.content;
  }
  return options;
}
