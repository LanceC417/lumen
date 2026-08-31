import BuildProfile from 'BuildProfile';
import {
  resolveWorkflowAvailability,
  resolveWorkflowEntryAvailability,
  WorkflowAvailability,
  WORKFLOW_LOCAL_VALIDATION_NOTICE
} from './WorkflowAvailabilityMath';

/** 编译期调试能力边界；不会创建权益，也不会写入任何发布验收证据。 */
export class WorkflowAvailabilityService {
  static get(kind: string): WorkflowAvailability {
    return resolveWorkflowAvailability(kind, BuildProfile.DEBUG);
  }

  static entry(kind?: string): WorkflowAvailability {
    return resolveWorkflowEntryAvailability(kind, BuildProfile.DEBUG);
  }

  static localValidationEnabled(): boolean {
    return BuildProfile.DEBUG === true;
  }

  static localValidationNotice(): string {
    return WORKFLOW_LOCAL_VALIDATION_NOTICE;
  }
}
