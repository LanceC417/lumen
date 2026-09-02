/** M2 的跨 ImageKit / LibRaw / 缓存稳定身份；修改任一像素语义时必须升级版本。 */
export const LIBRAW_REC2020_LINEAR_PROFILE_ID: string = 'LIBRAW_REC2020_D65_GAMMA1_V1';
export const IMAGEKIT_LINEAR_REC2020_PROFILE_ID: string = 'IMAGEKIT_LINEAR_BT2020_V1';
export const IMAGEKIT_SRGB_PROFILE_ID: string = 'IMAGEKIT_SRGB_V1';
export const RAW_PREVIEW_COLOR_PIPELINE_ID: string =
  'LIBRAW8_REC2020_LINEAR_TO_IMAGEKIT_SRGB_V1';

export type WorkingRasterPrimaries = 'REC2020_D65';
export type WorkingRasterTransfer = 'SCENE_LINEAR';

export interface WorkingRasterColorIdentity {
  primaries: WorkingRasterPrimaries;
  transfer: WorkingRasterTransfer;
  profileId: string;
}

export interface WorkingRasterCancelSignal {
  cancelled: boolean;
}

export const LINEAR_REC2020_WORKING_IDENTITY: WorkingRasterColorIdentity = {
  primaries: 'REC2020_D65',
  transfer: 'SCENE_LINEAR',
  profileId: IMAGEKIT_LINEAR_REC2020_PROFILE_ID
};
