export interface NativeVideoFinishResult {
  sampleCount: number;
  fileSize: number;
}

export interface LumenNativeVideo {
  createEncoder(outputPath: string, width: number, height: number, frameRate: number, bitrate: number): number;
  pushRgbaFrame(sessionId: number, rgba: ArrayBuffer, ptsUs: number,
    backgroundRed: number, backgroundGreen: number, backgroundBlue: number, interfaceVersion: 0): Promise<void>;
  finishEncoder(sessionId: number, eosPtsUs: number): Promise<NativeVideoFinishResult>;
  cancelEncoder(sessionId: number): Promise<void>;
}

declare const lumenNativeVideo: LumenNativeVideo;
export default lumenNativeVideo;
