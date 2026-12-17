# Owner checklist: Julia's General registry for ExponentialCMS

The release workflow (`.github/workflows/release.yml`) turns every tag `v<version>` into a GitHub release with the
source tarball and `SHA256SUMS`. Until the package is registered, it installs from the repository:
`pkg> add https://github.com/se7enxweb/exponentialcms-client-julia`.

Julia's [General registry](https://github.com/JuliaRegistries/General) has no account and no API key: a package is
registered by the JuliaRegistrator GitHub App, which opens a pull request on General for one commit of the
repository. A registered version is permanent, like a tag.

**State (2026-12-16): waiting for the owner.** 0.0.1 is a GitHub release (tag `v0.0.1`); it is not in General yet.

## What General checks (all met by 0.0.1)

- The name `ExponentialCMS`: at least five characters, CamelCase, no `Julia` and no `.jl`, not close to the name of
  a registered package.
- The first version is 0.0.1, 0.1.0 or 1.0.0: here `version = "0.0.1"` in Project.toml.
- `[compat]` for every dependency and for `julia` (here `julia = "1.10"`, HTTP, JSON3, StructTypes, Dates).
- An OSI license in the root: `LICENSE` (the MIT text; LICENSING.md has the three licenses to choose from).
- The repository is public and the package loads.

One check is likely to stop the automatic merge: General's AutoMerge expects the repository of a new package to end
in `/ExponentialCMS.jl.git`, and this one is `exponentialcms-client-julia`, the family name of every Exponential
client. AutoMerge then labels the pull request and a General maintainer merges it by hand once the comment in step 2
explains the name; that is allowed and common. (Renaming the repository to `ExponentialCMS.jl` would satisfy the
check, but break the family naming; not recommended.)

## 1. Install the JuliaRegistrator app

Signed in to GitHub as an owner of the se7enxweb organization:

1. Open <https://github.com/apps/juliaregistrator>, **Install** (or **Configure** if it is installed already).
2. Choose the organization `se7enxweb`, **Only select repositories**, add `exponentialcms-client-julia`, **Install**
   / **Save**.

## 2. Register 0.0.1

1. Open the commit the tag `v0.0.1` points to:
   <https://github.com/se7enxweb/exponentialcms-client-julia/commit/9fe901413056f623203bc4e0281f94213fb94c1c> (`git rev-list -n 1 v0.0.1`).
2. Add a comment on that commit (the comment box at the bottom of the page), exactly:

   ```text
   @JuliaRegistrator register

   Release notes:

   The first version of the Julia client of the Exponential content REST API, generated from the kernel's
   headless contract (OpenAPI 3.1). The repository is named exponentialcms-client-julia to match the other
   Exponential clients (exponentialcms-client-python, -ruby, -lua ...).
   ```

3. JuliaRegistrator answers in the commit's comments with a link to the pull request it opened on
   JuliaRegistries/General (titled "New package: ExponentialCMS v0.0.1").
4. A new package waits three days before AutoMerge merges it. Watch the pull request; if AutoMerge reports the
   repository name (above), add a comment there that the name follows the family of Exponential clients, and a
   General maintainer merges it.
5. After the merge, `pkg> add ExponentialCMS` works (after `pkg> registry update`).

## 3. Later versions

1. Raise `version` in Project.toml and `CLIENT_VERSION` in `src/ExponentialCMS.jl`, add the `## <version>` section
   to CHANGELOG.md, merge to `main` with green CI.
2. Tag that commit `v<version>` and push the tag: the Release workflow makes the GitHub release.
3. Comment `@JuliaRegistrator register` on the same commit, as in step 2. Versions after the first are merged
   automatically within minutes when the checks pass.

The tags are made by this repository's own release process, so the JuliaRegistries TagBot is not needed (it would
only find that the tag and the release exist already).

## Afterwards

- Change the install line of the client list (`pkg> add ExponentialCMS`) and the registry link to
  <https://juliahub.com/ui/Packages/General/ExponentialCMS> once the registration is merged.
