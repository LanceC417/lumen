export type ImportSource = '图库' | '文件';

export interface ImportedAsset {
  source: ImportSource;
  uri: string;
  fileName: string;
  extension: string;
  isRawCandidate: boolean;
  sizeText: string;
  sizeBytes: number;
  modifiedTimeText: string;
  isOriginalPhoto: boolean;
}
