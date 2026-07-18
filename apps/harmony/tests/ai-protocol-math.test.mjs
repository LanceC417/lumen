import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  validateAiProtocolRequest,
  validateAiToolInvocation
} from '../entry/src/main/ets/services/ai/AiProtocolMath.ts';

const localProvider = {
  providerId: 'lumen.local.engine',
  executionLocation: 'on-device',
  operationIds: ['lumen.mask.sky']
};

function validRequest() {
  return {
    requestId: 'request-001',
    providerId: 'lumen.local.engine',
    operationId: 'lumen.mask.sky',
    projectId: 'project-001',
    selectedLayerIds: ['layer-001'],
    inputs: [{
      assetId: 'asset-001',
      localUri: '/data/storage/el2/base/files/photo.png',
      mimeType: 'image/png',
      byteLength: 1024,
      checksum: 'fnv32-abcd'
    }],
    parameters: { strength: 0.8 },
    resultPlacement: 'new-mask',
    userConfirmedRemoteTransfer: false
  };
}

describe('ai protocol math', () => {
test('AI protocol accepts bounded local requests and non-destructive placement', () => {
  assert.deepEqual(validateAiProtocolRequest(localProvider, validRequest()), []);
});

test('remote AI requires explicit transfer confirmation', () => {
  const errors = validateAiProtocolRequest({ ...localProvider, executionLocation: 'remote' }, validRequest());
  assert.ok(errors.some((message) => message.includes('明确确认')));
});

test('AI protocol rejects missing bytes, duplicate assets and overwrite-like placements', () => {
  const request = validRequest();
  request.inputs.push({ ...request.inputs[0] });
  request.inputs[0].byteLength = 0;
  request.resultPlacement = 'replace-source';
  const errors = validateAiProtocolRequest(localProvider, request);
  assert.ok(errors.some((message) => message.includes('不完整')));
  assert.ok(errors.some((message) => message.includes('重复')));
  assert.ok(errors.some((message) => message.includes('新图层')));
});

test('class MCP tool protocol requires confirmation for destructive adapters', () => {
  const descriptor = {
    toolId: 'lumen.project.delete-layer',
    parameterNames: ['layer_id'],
    destructive: true
  };
  const invocation = {
    invocationId: 'invoke-001',
    toolId: descriptor.toolId,
    parameters: { layer_id: 'layer-001' },
    projectId: 'project-001',
    userConfirmed: false
  };
  const errors = validateAiToolInvocation(descriptor, invocation);
  assert.ok(errors.some((message) => message.includes('单独确认')));
  invocation.userConfirmed = true;
  assert.deepEqual(validateAiToolInvocation(descriptor, invocation), []);
});
});
