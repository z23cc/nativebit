// The form operation of `bench.ir.json`, for the type checker. nb-tsx checks
// each pointer against the IR itself.
declare module "@nativebit/tsx" {
  interface Operations {
    readonly bench_edit: {
      readonly readablePointer: "/text";
      readonly writeOnlyPointer: never;
      readonly reconcileOp: "bench_rows";
      readonly revisionPointer: "/revision";
    };
  }
}
export {};
