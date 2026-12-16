declare module "@nativebit/tsx" {
  // Extend with the application contract's generated Operations interface.
  export interface Operations {}

  export type OpName = keyof Operations;
  export type ReadablePointer<N extends OpName> =
    Operations[N] extends { readonly readablePointer: infer T } ? T : never;
  export type WriteOnlyPointer<N extends OpName> =
    Operations[N] extends { readonly writeOnlyPointer: infer T } ? T : never;
  export type ReconcileOp<N extends OpName> =
    Operations[N] extends { readonly reconcileOp: infer T } ? T : never;
  export type RevisionPointer<N extends OpName> =
    Operations[N] extends { readonly revisionPointer: infer T } ? T : never;

  export namespace JSX {
    interface Element { readonly __nbElement: unique symbol }
    interface ElementChildrenAttribute { children: {} }
    interface IntrinsicElements {}
  }

  type SignalValue<T> = T | (() => T);
  type Children = JSX.Element | string | number | boolean | null | undefined |
    readonly Children[];
  type TextChildren = string | number | boolean | null | undefined | readonly TextChildren[];
  type Action = (actionName: string, payload: string, generation: number) => void;
  type NodeProps = { key?: string | number; styleId?: SignalValue<number> };
  type Slot = string | (
    { field: string; styleId?: number } &
    ({ kind: "text"; fallback?: string } |
      { kind: "badge"; prefix?: string; fallback?: string } |
      { kind: "bool_badge"; trueLabel?: string; falseLabel?: string })
  );

  export interface Form<N extends OpName> {
    readonly operation: N;
    readonly handle: number;
  }

  export interface FormStatus {
    readonly dirty: boolean;
    readonly in_flight: boolean;
    readonly has_conflict: boolean;
    readonly has_frozen: boolean;
    /** Zero when the host has no live frozen intent handle. */
    readonly frozen_intent_h: number;
    readonly frozen_key_masked: string;
    readonly field_errors: readonly { readonly pointer: string; readonly code: string }[];
    readonly secret_has_value: boolean;
  }

  export function openForm<N extends OpName>(
    operation: N, baseRevision: string, seed: object,
  ): Form<N>;
  export function submitForm<N extends OpName>(form: Form<N>): void;
  export function readFormStatus<N extends OpName>(form: Form<N>): FormStatus;
  export function resolveConflict<N extends OpName>(
    form: Form<N>, action: "reload" | "rebase_keep" | "cancel",
  ): void;
  export function resolveFrozen(
    intentHandle: number, action: "replay_same_key" | "reconcile_read" |
      "mark_reconciled" | "abandon",
  ): void;

  export function createSignal<T>(initial: T): [() => T, (value: T) => void];
  export function Box(props: NodeProps & { layout?: string; children?: Children }): JSX.Element;
  export function Text(
    props: NodeProps & { text?: SignalValue<string | number>; children?: TextChildren },
  ): JSX.Element;
  export function Button(
    props: NodeProps & { action: string; label?: SignalValue<string>; onAction?: Action;
      children?: TextChildren },
  ): JSX.Element;
  export function Show(props: NodeProps & {
    when: SignalValue<boolean> | "has_conflict" | "has_frozen";
    /** Select a form for status checks. If omitted, any form in the mount can satisfy the condition. */
    form?: Form<OpName> | string;
    children?: Children;
  }): JSX.Element;
  export function VirtualList(props: NodeProps & {
    id: string;
    rowHeight: number;
    templateId?: string;
    viewportHeight?: number;
    selectedStyleId?: number;
    source?: SignalValue<boolean | number | readonly object[]>;
    selected?: SignalValue<string>;
    rowTemplate: { [name: string]: Slot };
    onAction?: Action;
    children?: Children;
  }): JSX.Element;

  // The compiler owns the diagnostic for these two forbidden spellings.
  type FieldProps<N extends OpName> = {
    form: string | Form<N>;
    value?: unknown;
    onInput?: (value: string) => unknown;
  };
  export function Field<N extends OpName>(props: FieldProps<N> & {
    pointer: ReadablePointer<NoInfer<N>>;
    widget?: "text" | "enum" | "stepper" | "checkbox";
  }): JSX.Element;
  export function SecretField<N extends OpName>(props: FieldProps<N> & {
    pointer: WriteOnlyPointer<NoInfer<N>>;
  }): JSX.Element;
}

declare module "@nativebit/tsx/jsx-runtime" {
  export import JSX = NativeJSX;
  import { JSX as NativeJSX } from "@nativebit/tsx";
}
