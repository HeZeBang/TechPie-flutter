
import common from '@ohos.app.ability.common';
import { AVVolumePanel } from '@kit.AudioKit';
import { FlutterPage } from '@ohos/flutter_ohos'

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

AppStorage.setOrCreate<number>('techpie.elrc.volumeLevel', 0);
AppStorage.setOrCreate<boolean>('techpie.elrc.volumeActive', false);

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";
  @StorageProp('techpie.elrc.volumeLevel') volumeLevel: number = 0;
  @StorageProp('techpie.elrc.volumeActive') volumeActive: boolean = false;

  build() {
    Stack() {
      Column() {
        FlutterPage({ viewId: this.viewId })
      }
      .width('100%')
      .height('100%')

      if (this.volumeActive) {
        AVVolumePanel({
          volumeLevel: this.volumeLevel,
          volumeParameter: {
            position: {
              x: -1000,
              y: -1000,
            },
          },
        })
          .width(40)
          .height(120)
      }
    }
    .width('100%')
    .height('100%')
  }

  onBackPress(): boolean {
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}