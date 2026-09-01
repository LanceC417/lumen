export interface AdminRequestTicket {
  readonly channel: string;
  readonly epoch: number;
  readonly controller: AbortController;
}

/** 口令/会话变更立即取消旧请求；同一区域只接纳最后一次响应。 */
export class AdminRequestScope {
  private epoch = 0;
  private readonly pending = new Map<string, AdminRequestTicket>();

  begin(channel: string): AdminRequestTicket {
    this.pending.get(channel)?.controller.abort();
    const ticket = { channel, epoch: this.epoch, controller: new AbortController() };
    this.pending.set(channel, ticket);
    return ticket;
  }

  isCurrent(ticket: AdminRequestTicket): boolean {
    return ticket.epoch === this.epoch && !ticket.controller.signal.aborted &&
      this.pending.get(ticket.channel) === ticket;
  }

  invalidate(): void {
    this.epoch += 1;
    for (const ticket of this.pending.values()) ticket.controller.abort();
    this.pending.clear();
  }
}
