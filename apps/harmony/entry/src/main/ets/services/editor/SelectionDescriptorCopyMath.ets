import { SelectionDescriptor, SelectionOperation, SelectionPoint } from '../../models/SelectionContracts';

/** 深复制选择描述，确保编辑历史快照之间不共享可变点数组。 */
export function copySelectionDescriptor(descriptor: SelectionDescriptor): SelectionDescriptor {
  const operations: SelectionOperation[] = [];
  for (let operationIndex = 0; operationIndex < descriptor.operations.length; operationIndex += 1) {
    const sourceOperation = descriptor.operations[operationIndex];
    const points: SelectionPoint[] = [];
    for (let pointIndex = 0; pointIndex < sourceOperation.points.length; pointIndex += 1) {
      points.push({
        x: sourceOperation.points[pointIndex].x,
        y: sourceOperation.points[pointIndex].y
      });
    }
    operations.push({
      operationId: sourceOperation.operationId,
      shapeKind: sourceOperation.shapeKind,
      combineMode: sourceOperation.combineMode,
      x: sourceOperation.x,
      y: sourceOperation.y,
      width: sourceOperation.width,
      height: sourceOperation.height,
      points,
      featherRadius: sourceOperation.featherRadius,
      createdAt: sourceOperation.createdAt
    });
  }
  return {
    schemaVersion: descriptor.schemaVersion,
    coordinateSpace: 'layer-pixels',
    targetLayerId: descriptor.targetLayerId,
    width: descriptor.width,
    height: descriptor.height,
    operations,
    createdAt: descriptor.createdAt,
    updatedAt: descriptor.updatedAt
  };
}
