# Ordering

A small order-taking context, written to show one shape of domain-driven design rather than to
ship anything. It has one job: let a customer build a draft order out of lines, place it once it
is worth billing for, and cancel it for as long as billing has not already seen it. Everything
else — payment, fulfilment, catalogue pricing — belongs to a different context this package does
not model.

## Why this exists

Most DDD write-ups either stay abstract (a diagram of circles and arrows) or sprawl across a real
production codebase where the pattern is buried under unrelated concerns. This package is neither:
it is small enough to read end to end in a few minutes, and concrete enough that every term below
points at an actual file rather than a paragraph of theory.

If you already know the vocabulary, skip to *How the folders map to layers*. If you are reviewing
this repository as a first look at the app rather than at the pattern, skip straight to
*Try the review* at the bottom — nothing here needs to make sense first.

## Glossary

The seven terms below are the whole of the vocabulary this package uses. They come from Eric
Evans' *Domain-Driven Design* and, for the sixth, from Robert C. Martin's writing on application
services; nothing here is invented for this example.

### Aggregate

A cluster of objects treated as one unit for the purpose of data changes, with one member — the
**aggregate root** — as the only door in. Nothing outside the aggregate holds a reference to what
is inside it; every change goes through the root, which is what lets the root enforce a rule that
spans several of its own parts.

`Order` is this context's one aggregate. Its lines cannot be added, removed or read for mutation
except through `Order` itself — `add(_:)` is the only way a line joins one, and once an order is
placed even that door closes.

### Entity

Something with a identity that persists across changes to its attributes — two entities are the
same entity if they have the same identity, even if every field differs, and different entities
with identical fields are still different things.

`OrderLine` is an entity: two lines for the same product, at the same price, are still two
distinct lines if a customer asks for the same item twice in separate lines rather than doubling
the quantity of one.

### Value Object

Something with no identity of its own — two value objects with the same attributes *are* the same
value, and a value object is immutable: changing an amount means replacing it with a different
`Money`, never mutating the one that exists.

`Money` and `CustomerID` are value objects. Neither answers "which one is this", only "what is
this worth" or "which customer does this name" — the answer is the value itself, not a reference
to it.

### Repository

A collection-like interface for finding and storing aggregates, which hides whatever actually
persists them — a database, a file, or nothing at all — behind two operations: find one, save one.

`OrderRepository` is the protocol; `InMemoryOrderRepository` is the one implementation this
package ships, useful for tests and for this example and for nothing resembling production.

### Domain Event

Something that happened in the domain that other parts of the system, possibly in a different
bounded context entirely, might care about. A domain event is a fact, past tense, and it carries
everything a reader needs without asking the aggregate again — by the time it is read, the
aggregate that raised it may already have moved on.

`OrderPlaced` is this context's one event so far. Billing, in a real system, would subscribe to
it; this package only raises it.

### Application Service

The layer that orchestrates a use case without holding any business rule itself: it loads
aggregates through their repositories, calls the one method on them that expresses what the user
asked for, saves the result, and publishes whatever event came out. If a rule needs stating, it
belongs in the aggregate or in a specification, not here.

`PlaceOrderService` is this context's one application service. Reading it end to end is reading
the whole use case, because everything it delegates to is one line's call.

### Specification

A predicate about an aggregate, given its own name and its own type instead of being inlined as a
boolean expression at the one call site that happens to need it today. A specification is useful
exactly when a second call site is expected to ask the same question, or when the question is
likely to grow more cases than a single `if` should carry.

## How the folders map to layers

```
Sources/Ordering/
  Domain/            the aggregate, its entities and value objects, the repository protocol,
                      and (once one exists) the specifications that judge an aggregate from
                      outside it
  Domain/Events/      what the domain has to say once something in it has happened
  Application/        the services that orchestrate a use case over the domain
  Infrastructure/      the one adapter this package ships for the domain's own ports
Tests/OrderingTests/   what pins the aggregate's invariants down
```

The rule the folders enforce: `Domain` never imports `Application` or `Infrastructure`, and
`Application` never imports `Infrastructure` directly — it is handed a repository through
`PlaceOrderService`'s initializer, the same way the app you are reviewing is handed a
`ReviewAdapter` rather than reaching for git itself.

## A walk through one use case

Placing an order, end to end, touches exactly four files:

1. A caller builds an `Order` with `add(_:)`, one line per product.
2. The caller hands the order's id to `PlaceOrderService.place(_:)`.
3. The service loads it back through `OrderRepository`, calls `Order.place()`, and saves the
   result.
4. `Order.place()` checks its own invariant — an order with no lines cannot be placed — and, if it
   holds, returns an `OrderPlaced` the service publishes.

Nothing outside `Order` decides whether an order is allowed to be placed. That is the point of
keeping the rule on the aggregate rather than in the service that happens to call it first.

## What this example deliberately skips

Payment, catalogue pricing, tax, and fulfilment are all out of scope — each is its own bounded
context in a real system, with its own aggregates and its own reasons to disagree with this one
about what a "line" even is. Modelling them here would turn a short read into a long one without
teaching the pattern any better. Where a real system would call out to one of those contexts,
this one either has nothing at that seam yet or throws in `PlaceOrderService`.

## Running the tests

```sh
swift test
```

There is no CI configuration in this package — it exists to be read, not to be built by a
pipeline. `swift build` and `swift test` both work if you want to confirm the code is not just
prose, but that is not what this repository is here to demonstrate.

## Try the review

This repository is what CodeReview's chooser builds when you click **Create Example Repository**
with an empty **Recent** group. It ships one commit — the state described above, before `cancel()`
existed — and then a set of uncommitted changes: the aggregate growing that capability, this
README edited in two places far enough apart that walking its hunks means scrolling, a plain move,
a move that carries an edit with it, a file deleted because the aggregate now owns what it used to
do, and two new files.

Nothing here needs a GitHub token or a network connection — it is a working tree, on this machine,
built the same way every time. Reviewing it end to end, and marking every hunk along the way, is
the fastest way to see what the three modes — file, hunk and line — feel like before pointing the
app at a repository you actually care about.

Every click on **Create Example Repository** deletes and rebuilds this folder from scratch, so
nothing you mark here is worth keeping. That is deliberate: the point is to see the review
surface, not to leave a real trail through a fictional codebase.
