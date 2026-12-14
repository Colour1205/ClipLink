// Debug builds only: `aa start -a EntryAbility -b <bundle> --ps debugCopy "<text>"`
// puts the text on the system clipboard, as if the user had copied it, so a
// field test can send a clip from the phone without touching the screen.

import BuildProfile from 'BuildProfile';
import { Want } from '@kit.AbilityKit';
import pasteboard from '@ohos.pasteboard';
import { hilog } from '@kit.PerformanceAnalysisKit';

export function acceptDebugCopy(want: Want): void {
  if (!BuildProfile.DEBUG) return;
  const text: Object | undefined = want.parameters?.['debugCopy'];
  if (typeof text !== 'string') return;
  const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
  pasteboard.getSystemPasteboard().setData(data).then(() => {
    hilog.info(0x0001, 'ClipLinkNet', 'debug: copied "%{public}s"', text);
  }).catch((e: Error) => {
    hilog.info(0x0001, 'ClipLinkNet', 'debug: copy failed %{public}s', e.message);
  });
}
