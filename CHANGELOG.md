# Changelog

## 0.0.1

- Added: The Julia client of the content REST API `/api/content/v1`, generated from the kernel's core contract
  (OpenAPI 3.1, schema da5fb4df49c5): a typed struct for every schema, read with JSON3 and StructTypes, and a function
  for every operation, with its arguments checked against the contract before anything is sent.
- Added: Julia 1.10 and later on HTTP.jl, with a transport of your own as an option; errors with the RFC 9457 problem
  details of the API and `Retry-After`, 304 to `If-None-Match` as `NotModified`, and the headers of an answer (ETag,
  schema hash, cache tags, request id).
- Added: `each_child` iterates the children of a location through the cursors; `children_table` makes rows of a page
  for DataFrames.jl or any Tables.jl sink.
- Added: CI validates the contract, checks that the generated client is current, runs the tests on the current Julia
  and the long-term support release (with HTTP.jl against a stand-in server) and builds the Documenter manual; the
  Contract workflow regenerates the client from the kernel's current contract and opens a pull request; the Release
  workflow publishes a tag as a GitHub release.
