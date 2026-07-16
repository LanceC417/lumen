import { EditorSession } from '../../models/EditorSession';
import {
  LUMEN_SELECTION_SCHEMA_VERSION,
  SelectionCombineMode,
  SelectionDescriptor,
  SelectionError,
  SelectionOperation,
  SelectionPoint,
  SelectionShapeKind
} from '../../models/SelectionContracts';
import { EditorSessionService } from './EditorSessionService';
import { validateSelectionDescriptor } from './SelectionRasterMath';

export interface SelectionBoundsInput {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface SelectionTargetInput {
  targetLayerId?: string;
  width: number;
  height: number;
  combineMode: SelectionCombineMode;
  featherRadius: number;
}

/** 构建和修改项目中的非破坏活动选区，所有返回值都可直接进入现有历史快照。 */
export class SelectionService {
  private static operationSequence: number = 0;

  static applyRectangle(
    session: EditorSession,
    target: SelectionTargetInput,
    bounds: SelectionBoundsInput
  ): EditorSession {
    const operation = SelectionService.shapeOperation('rectangle', target, bounds, []);
    return SelectionService.applyOperation(session, target, operation);
  }

  static applyEllipse(
    session: EditorSession,
    target: SelectionTargetInput,
    bounds: SelectionBoundsInput
  ): EditorSession {
    const operation = SelectionService.shapeOperation('ellipse', target, bounds, []);
    return SelectionService.applyOperation(session, target, operation);
  }

  static applyPolygon(
    session: EditorSession,
    target: SelectionTargetInput,
    inputPoints: SelectionPoint[]
  ): EditorSession {
    if (inputPoints.length < 3) {
      throw new SelectionError('INVALID_GEOMETRY', '自由多边形选区至少需要 3 个顶点');
    }
    const points: SelectionPoint[] = [];
    let left = Number.POSITIVE_INFINITY;
    let top = Number.POSITIVE_INFINITY;
    let right = Number.NEGATIVE_INFINITY;
    let bottom = Number.NEGATIVE_INFINITY;
    for (let index = 0; index < inputPoints.length; index += 1) {
      const point = inputPoints[index];
      if (!Number.isFinite(point.x) || !Number.isFinite(point.y)) {
        throw new SelectionError('INVALID_GEOMETRY', '自由多边形包含无效坐标');
      }
      points.push({ x: point.x, y: point.y });
      left = Math.min(left, point.x);
      top = Math.min(top, point.y);
      right = Math.max(right, point.x);
      bottom = Math.max(bottom, point.y);
    }
    const bounds: SelectionBoundsInput = {
      x: left,
      y: top,
      width: right - left,
      height: bottom - top
    };
    const operation = SelectionService.shapeOperation('polygon', target, bounds, points);
    return SelectionService.applyOperation(session, target, operation);
  }

  /** 反选按时间顺序追加，反选之后继续执行增、减、交仍以当时可见选区为基础。 */
  static invert(session: EditorSession): EditorSession {
    const current = EditorSessionService.getSelection(session);
    if (current === undefined) {
      throw new SelectionError('NO_SELECTION', '当前没有可反选的活动选区');
    }
    const now = Date.now();
    const next = SelectionService.copyDescriptor(current);
    next.operations.push({
      operationId: SelectionService.operationId(now),
      shapeKind: 'invert',
      combineMode: 'replace',
      x: 0,
      y: 0,
      width: 0,
      height: 0,
      points: [],
      featherRadius: 0,
      createdAt: now
    });
    next.updatedAt = now;
    SelectionService.assertDescriptor(next);
    return EditorSessionService.setSelection(session, next);
  }

  static setOperationFeather(session: EditorSession, operationId: string, featherRadius: number): EditorSession {
    const current = EditorSessionService.getSelection(session);
    if (current === undefined) {
      throw new SelectionError('NO_SELECTION', '当前没有可修改羽化的活动选区');
    }
    if (!Number.isFinite(featherRadius) || featherRadius < 0) {
      throw new SelectionError('INVALID_GEOMETRY', '羽化半径不能为负数');
    }
    const next = SelectionService.copyDescriptor(current);
    let found = false;
    for (let index = 0; index < next.operations.length; index += 1) {
      if (next.operations[index].operationId === operationId && next.operations[index].shapeKind !== 'invert') {
        next.operations[index].featherRadius = featherRadius;
        found = true;
        break;
      }
    }
    if (!found) {
      throw new SelectionError('INVALID_GEOMETRY', '没有找到可修改羽化的选区操作');
    }
    next.updatedAt = Date.now();
    SelectionService.assertDescriptor(next);
    return EditorSessionService.setSelection(session, next);
  }

  static clear(session: EditorSession): EditorSession {
    return EditorSessionService.clearSelection(session);
  }

  private static applyOperation(
    session: EditorSession,
    target: SelectionTargetInput,
    operation: SelectionOperation
  ): EditorSession {
    const targetLayerId = SelectionService.targetLayerId(session, target.targetLayerId);
    const now = operation.createdAt;
    const current = EditorSessionService.getSelection(session);
    let next: SelectionDescriptor;
    let mode = target.combineMode;
    if (current === undefined) {
      if (mode === 'subtract' || mode === 'intersect') {
        throw new SelectionError('NO_SELECTION', '减去或相交需要先建立一个活动选区');
      }
      mode = 'replace';
    }
    operation.combineMode = mode;
    if (current === undefined || mode === 'replace') {
      next = {
        schemaVersion: LUMEN_SELECTION_SCHEMA_VERSION,
        coordinateSpace: 'layer-pixels',
        targetLayerId,
        width: target.width,
        height: target.height,
        operations: [operation],
        createdAt: now,
        updatedAt: now
      };
    } else {
      if (current.targetLayerId !== targetLayerId || current.width !== target.width ||
        current.height !== target.height) {
        throw new SelectionError('TARGET_MISMATCH', '增、减、交必须作用于同一图层和同一像素尺寸');
      }
      next = SelectionService.copyDescriptor(current);
      next.operations.push(operation);
      next.updatedAt = now;
    }
    SelectionService.assertDescriptor(next);
    return EditorSessionService.setSelection(session, next);
  }

  private static shapeOperation(
    shapeKind: SelectionShapeKind,
    target: SelectionTargetInput,
    bounds: SelectionBoundsInput,
    points: SelectionPoint[]
  ): SelectionOperation {
    if (!Number.isFinite(bounds.x) || !Number.isFinite(bounds.y) || !Number.isFinite(bounds.width) ||
      !Number.isFinite(bounds.height) || bounds.width <= 0 || bounds.height <= 0 ||
      !Number.isInteger(target.width) || !Number.isInteger(target.height) || target.width <= 0 || target.height <= 0 ||
      !Number.isFinite(target.featherRadius) || target.featherRadius < 0) {
      throw new SelectionError('INVALID_GEOMETRY', '选区尺寸、边界或羽化参数无效');
    }
    const now = Date.now();
    return {
      operationId: SelectionService.operationId(now),
      shapeKind,
      combineMode: target.combineMode,
      x: bounds.x,
      y: bounds.y,
      width: bounds.width,
      height: bounds.height,
      points,
      featherRadius: target.featherRadius,
      createdAt: now
    };
  }

  private static targetLayerId(session: EditorSession, requested?: string): string {
    const target = requested === undefined || requested.trim() === '' ? session.selectedLayerId : requested.trim();
    if (target === '') {
      throw new SelectionError('INVALID_TARGET', '请先选择一个像素图层');
    }
    return target;
  }

  private static operationId(timestamp: number): string {
    SelectionService.operationSequence += 1;
    return `selection-${timestamp}-${SelectionService.operationSequence}`;
  }

  private static assertDescriptor(descriptor: SelectionDescriptor): void {
    try {
      validateSelectionDescriptor(descriptor);
    } catch (error) {
      const message = (error as Error).message;
      if (message.indexOf('work limit') >= 0) {
        throw new SelectionError('WORK_LIMIT_EXCEEDED', '选区过于复杂，请减少顶点、操作或羽化范围');
      }
      if (message.indexOf('point count') >= 0) {
        throw new SelectionError('TOO_MANY_POINTS', '自由多边形顶点数量超出限制');
      }
      if (message.indexOf('operation history') >= 0) {
        throw new SelectionError('TOO_MANY_OPERATIONS', '选区组合操作数量超出限制');
      }
      throw new SelectionError('INVALID_GEOMETRY', message === '' ? '选区描述无效' : message);
    }
  }

  private static copyDescriptor(source: SelectionDescriptor): SelectionDescriptor {
    const operations: SelectionOperation[] = [];
    for (let index = 0; index < source.operations.length; index += 1) {
      const operation = source.operations[index];
      const points: SelectionPoint[] = [];
      for (let pointIndex = 0; pointIndex < operation.points.length; pointIndex += 1) {
        points.push({ x: operation.points[pointIndex].x, y: operation.points[pointIndex].y });
      }
      operations.push({
        operationId: operation.operationId,
        shapeKind: operation.shapeKind,
        combineMode: operation.combineMode,
        x: operation.x,
        y: operation.y,
        width: operation.width,
        height: operation.height,
        points,
        featherRadius: operation.featherRadius,
        createdAt: operation.createdAt
      });
    }
    return {
      schemaVersion: source.schemaVersion,
      coordinateSpace: 'layer-pixels',
      targetLayerId: source.targetLayerId,
      width: source.width,
      height: source.height,
      operations,
      createdAt: source.createdAt,
      updatedAt: source.updatedAt
    };
  }
}
