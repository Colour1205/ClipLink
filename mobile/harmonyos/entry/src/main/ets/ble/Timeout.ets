// A promise bounded in time: what it resolves to, or `fallback` once `ms`
// pass first. The timer goes either way.

export function withTimeout<T>(promise: Promise<T>, ms: number, fallback: T): Promise<T> {
  return new Promise<T>((resolve: (value: T) => void, reject: (e: Error) => void) => {
    const timer: number = setTimeout(() => resolve(fallback), ms);
    promise.then((value: T) => {
      clearTimeout(timer);
      resolve(value);
    }, (e: Error) => {
      clearTimeout(timer);
      reject(e);
    });
  });
}
