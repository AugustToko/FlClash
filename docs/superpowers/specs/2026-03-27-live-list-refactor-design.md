# Live List Refactor Design

Date: 2026-03-27
Project: FlClash
Scope: `LogsView`, `RequestsView`, `ConnectionsView`

## Summary

This iteration refactors the shared view-layer behavior used by the desktop real-time list pages without changing their external behavior. The target pages are:

- `lib/views/logs.dart`
- `lib/views/connection/requests.dart`
- `lib/views/connection/connections.dart`

These pages currently duplicate the same local state pattern:

- search query handling
- keyword accumulation
- auto-scroll-to-end toggling
- `ScrollController` ownership
- empty-state switching
- list + scrollbar + scroll-to-end composition
- throttled or periodic updates into a local `ValueNotifier`

The refactor will extract that pattern into a focused shared layer so future optimizations land in one place instead of three.

## Problem

The current implementation has three separate stateful pages that are structurally very similar but diverge in small details. That creates three concrete costs:

1. Behavior fixes are expensive because the same lifecycle logic is copied in multiple places.
2. Real-time update behavior is inconsistent because `logs` and `requests` use throttled provider-fed updates while `connections` uses page-owned polling.
3. Future features for real-time lists, such as new actions or desktop-specific polish, will require touching multiple files again.

This is a view-layer maintainability problem, not a business-logic problem. The existing provider contracts and `coreController` contracts are already sufficient for this iteration.

## Goals

- Remove duplicated real-time list page infrastructure from the three target pages.
- Keep existing user-visible behavior stable.
- Keep business data sources unchanged.
- Make periodic refresh an optional shared capability rather than a one-off page implementation.
- Reduce the amount of page-specific lifecycle code in the three views.

## Non-Goals

- No provider redesign.
- No `coreController` API redesign.
- No new global state.
- No dependency or submodule repair in this iteration.
- No UI redesign for list items or detail sheets.
- No unrelated refactoring outside the target pages and their shared support code.

## Current Context

### Logs

`LogsView` owns:

- a `ValueNotifier<LogsState>`
- a `ScrollController`
- local search and keyword updates
- throttled syncing from `logsProvider`
- floating action button state for auto-scroll

### Requests

`RequestsView` owns nearly the same structure as `LogsView`, but backed by `TrackerInfosState` and `requestsProvider`.

### Connections

`ConnectionsView` owns:

- a `ValueNotifier<TrackerInfosState>`
- a `ScrollController`
- search and keyword updates
- an internal polling timer
- actions for clearing and blocking connections

The pages differ in data source and item rendering, but the page shell is the same pattern.

## Options Considered

### Option A: Pure view extraction

Extract only the common scaffold and keep each page's state ownership local.

Pros:

- Lowest short-term risk
- Minimal movement of state code

Cons:

- Leaves duplicated controller logic in three files
- `connections` polling remains a special case outside the shared path

### Option B: Shared live-list state + scaffold

Extract both the shared page shell and the shared local-state/lifecycle behavior into a generic live-list abstraction.

Pros:

- Best maintainability payoff for this scope
- Centralizes throttling, polling, auto-scroll, and disposal concerns
- Keeps business logic untouched

Cons:

- Slightly larger structural change than a pure UI extraction

### Option C: Shared refactor plus environment repair

Do Option B and also repair the missing local `tray_manager` dependency chain so full analysis works again.

Pros:

- Improves both code and local verification environment

Cons:

- Broadens scope into repository/environment maintenance
- Higher uncertainty because the missing package is outside the targeted view refactor

## Decision

Choose Option B.

This gives a clear maintainability improvement while staying inside the user-facing behavior envelope. It also avoids mixing a contained refactor with a repository environment repair task that should be handled separately.

## Proposed Design

### Shared State Model

Introduce a generic local state container for live list pages:

- `items`
- `query`
- `keywords`
- `autoScrollToEnd`

This state remains page-local. It is not promoted to Riverpod or any global singleton because:

- it represents purely ephemeral UI state
- it does not need cross-page synchronization
- keeping it local reduces surface area and regression risk

### Shared Controller Layer

Introduce a shared controller or helper object responsible for:

- owning `ScrollController`
- owning `ValueNotifier<LiveListState<T>>`
- applying incoming item updates
- optionally throttling provider-driven updates
- optionally polling via timer for pages that need periodic refresh
- stopping timers and preventing writes after disposal

The controller must be configurable enough to support two update modes:

1. Push mode: `logs` and `requests` receive new data from existing providers and forward it into the shared controller.
2. Poll mode: `connections` requests fresh data periodically through a supplied async refresh callback.

### Shared Scaffold Layer

Introduce a reusable live-list page scaffold that composes:

- `CommonScaffold`
- search callback wiring
- keyword update wiring
- optional page actions
- optional floating action button for auto-scroll
- empty state rendering
- `CommonScrollBar`
- `ScrollToEndBox`
- list builder content

This shared scaffold is responsible for the repeated shell behavior only. It does not know how to render a `LogItem` or a `TrackerInfoItem`.

### Page Responsibilities After Refactor

Each target page should only define:

- title
- data source wiring
- optional page actions
- empty-state content
- row rendering
- any item-specific callbacks

That means:

- `LogsView` still owns export behavior and log row rendering.
- `RequestsView` still owns request row rendering.
- `ConnectionsView` still owns connection actions and the refresh callback used for polling.

## Data Flow

### Logs and Requests

1. Existing provider emits a new list.
2. Page listens to the provider as it does today.
3. Page forwards the latest list into the shared live-list controller.
4. Shared controller applies throttling if configured.
5. Shared scaffold rebuilds against the controller's local state.

### Connections

1. Shared controller starts a periodic timer when the page is initialized.
2. Timer calls the supplied async refresh callback.
3. Returned list is written into the shared local state.
4. Manual actions such as close single connection or clear all connections call the same refresh path after mutation.

## Error Handling and Lifecycle Rules

- The refactor does not change business error semantics from providers or `coreController`.
- Shared controller must not write state after the page is disposed.
- Shared controller must cancel timers reliably in `dispose`.
- Shared controller must tolerate repeated updates with equivalent lists and avoid unnecessary state writes where practical.
- Manual refresh actions must go through the same shared update path used by polling so refresh behavior stays consistent.

## Behavior Preservation Requirements

### Logs

- search remains available
- keyword chips still append back into the search keyword state
- auto-scroll toggle remains available
- export action remains available
- empty state remains available

### Requests

- search remains available
- keyword chips still append back into the search keyword state
- auto-scroll toggle remains available
- empty state remains available

### Connections

- search remains available
- keyword chips still append back into the search keyword state
- periodic refresh remains available
- single-connection blocking remains available
- clear-all action remains available
- empty state remains available

## Verification Plan

Expected verification for this iteration:

- `dart format` on touched files
- static analysis on touched files if dependency resolution allows it
- manual code review of lifecycle paths for timer disposal and throttled updates

Known environment blocker:

- Full `flutter analyze` currently cannot run because the repository is missing the local `plugins/tray_manager/packages/tray_manager` package content.
- This blocker is external to the live-list refactor and is not solved by this design.

## Risks

### Risk: Over-generalization

If the abstraction becomes too broad, it will make the page code harder to follow.

Mitigation:

- keep the abstraction scoped specifically to real-time list pages
- avoid introducing global state or cross-feature framework code

### Risk: Hidden behavior drift

Because the pages are similar but not identical, careless extraction could silently alter one page's behavior.

Mitigation:

- keep item rendering and page-specific actions outside the shared layer
- preserve existing provider and controller entry points
- verify each page against a behavior checklist during implementation

### Risk: Polling lifecycle bugs

Moving `connections` polling into shared infrastructure could introduce double timers or writes after disposal.

Mitigation:

- keep a single polling owner
- ensure timer startup and cancellation are explicit
- ensure refresh entry points are shared between polling and manual actions

## Implementation Boundaries

The implementation should stay focused on:

- new shared live-list support code
- refactoring the three target pages to use it
- preserving existing item widgets and interaction behavior

The implementation should avoid:

- unrelated widget cleanup
- broader page redesign
- changes to unrelated providers or models

## Expected Outcome

After the refactor:

- the three live-list pages will be materially smaller
- repeated lifecycle code will exist in one place
- future work on search, auto-scroll, or list-shell behavior will be cheaper and safer
- the codebase will be better prepared for continued iteration on desktop real-time views
