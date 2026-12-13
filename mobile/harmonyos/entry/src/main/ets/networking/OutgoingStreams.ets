// The files this side is streaming, per link. Keyed by the link itself and the
// file's lowercase hash, so a stream on one link to a peer never blocks a
// request that comes over another (a BLE link parked when IP came back, say,
// whose stream is still winding down), nor takes its acknowledgements. Windows
// keys its streams by connection the same way (ClipLinkEngine.LinkWork.cs).

import { AckWindow, ChunkSender, HandedChunk } from './FileFlow';

// One file under way on one link.
export class OutgoingStream {
  readonly acks: AckWindow | null;
  // The link was parked or closed: no further chunk goes.
  cut: boolean = false;

  constructor(acks: AckWindow | null) {
    this.acks = acks;
  }

  stop(): void {
    this.cut = true;
    this.acks?.cancel();
  }
}

// A sender that stops at the next chunk once its stream is cut, whether or
// not the receiver acknowledges chunks.
export class CuttableSender implements ChunkSender {
  private readonly inner: ChunkSender;
  private readonly stream: OutgoingStream;

  constructor(inner: ChunkSender, stream: OutgoingStream) {
    this.inner = inner;
    this.stream = stream;
  }

  more(): boolean {
    return !this.stream.cut && this.inner.more();
  }

  send(index: number): Promise<HandedChunk | null> {
    return this.inner.send(index);
  }
}

export class OutgoingStreams<L> {
  private byLink: Map<L, Map<string, OutgoingStream>> = new Map<L, Map<string, OutgoingStream>>();

  // A new stream of `fileHash` on `link`, or null if one is already under way
  // there (the push on copy and the receiver's own request both ask for it).
  begin(link: L, fileHash: string, acks: AckWindow | null): OutgoingStream | null {
    let streams: Map<string, OutgoingStream> | undefined = this.byLink.get(link);
    if (streams === undefined) {
      streams = new Map<string, OutgoingStream>();
      this.byLink.set(link, streams);
    }
    const key: string = fileHash.toLowerCase();
    if (streams.has(key)) return null;
    const stream: OutgoingStream = new OutgoingStream(acks);
    streams.set(key, stream);
    return stream;
  }

  // The stream ended; its acknowledgements still on their way find nothing.
  end(link: L, fileHash: string, stream: OutgoingStream): void {
    stream.acks?.cancel();
    const streams: Map<string, OutgoingStream> | undefined = this.byLink.get(link);
    const key: string = fileHash.toLowerCase();
    if (streams === undefined || streams.get(key) !== stream) return;
    streams.delete(key);
    if (streams.size === 0) this.byLink.delete(link);
  }

  // A file_ack that came over `link`. One for a stream on another link, or
  // none, is ignored.
  ack(link: L, fileHash: string, index: number): void {
    this.byLink.get(link)?.get(fileHash.toLowerCase())?.acks?.ack(index);
  }

  // The link was parked or closed: every stream on it stops, and a new
  // request for the same file over it starts afresh.
  cut(link: L): void {
    const streams: Map<string, OutgoingStream> | undefined = this.byLink.get(link);
    if (streams === undefined) return;
    this.byLink.delete(link);
    streams.forEach((stream: OutgoingStream) => { stream.stop(); });
  }

  streaming(link: L, fileHash: string): boolean {
    return this.byLink.get(link)?.has(fileHash.toLowerCase()) ?? false;
  }
}
