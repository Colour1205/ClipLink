// A BleStream after Ident, shaped as the TcpLike that PeerConnection and
// TcpLineChannel already drive: the handshake and the session lines run over
// it unchanged (docs/ble-wire.md §8). It has no address.

import socket from '@ohos.net.socket';
import { MessageRelay, TcpLike } from '../networking/PeerConnection';
import { utf8Bytes } from './BleBytes';
import { BleStream } from './BleStream';
import { CloseReason } from './SegmentCodec';
import { StreamClose } from './ReorderBuffer';

// Each message gets an ArrayBuffer of its own: the line channel frees it once
// framed (see SpentBuffers).
function ownBuffer(bytes: Uint8Array): ArrayBuffer {
  return bytes.slice().buffer as ArrayBuffer;
}

function messageInfo(bytes: Uint8Array): socket.SocketMessageInfo {
  const message: ArrayBuffer = ownBuffer(bytes);
  return { message: message, remoteInfo: { address: '', family: 'IPv4', port: 0, size: message.byteLength } };
}

export class BleLinkAdapter implements TcpLike {
  private stream: BleStream;
  private relay: MessageRelay = new MessageRelay();
  private readerUnread: () => number = () => 0;

  // first: bytes that came behind Ident's last message, before this existed.
  constructor(stream: BleStream, first: Uint8Array[]) {
    this.stream = stream;
    for (const bytes of first) this.relay.message(messageInfo(bytes));
    stream.setSink((bytes: Uint8Array) => this.relay.message(messageInfo(bytes)));
    stream.setUnread(() => this.relay.heldBytes + this.readerUnread());
    stream.onEnd(() => this.relay.close());
  }

  get endedBy(): StreamClose | null {
    return this.stream.endedBy;
  }

  // The bytes the reader on top (the line channel) holds unread.
  countUnread(unread: () => number): void {
    this.readerUnread = unread;
  }

  onMessage(callback: (info: socket.SocketMessageInfo) => void): void {
    this.relay.onMessage(callback);
  }

  onClose(callback: () => void): void {
    this.relay.onClose(callback);
  }

  send(options: socket.TCPSendOptions): Promise<void> {
    const data: string | ArrayBuffer = options.data;
    const bytes: Uint8Array = typeof data === 'string' ? utf8Bytes(data) : new Uint8Array(data);
    return this.stream.write(bytes);
  }

  close(): Promise<void> {
    this.stream.close(CloseReason.Normal);
    return Promise.resolve();
  }
}
