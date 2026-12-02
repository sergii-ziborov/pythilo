---
title: "Python in December 2026: ty 1.0, the ?? operator and a JIT deadline"
description: "Python since early November 2026: 3.14.11 moves to 8 December, the ?? operator is accepted, ty reaches 1.0, and PyPI meets a .pth credential stealer."
date: 2026-12-01
updated: 2026-12-02
author: Pythilo
cover: /blog/python-news-december-2026/cover.png
coverAlt: "Abstract illustration: a flight of translucent cobalt blue glass steps rises from the lower left to the upper right of a dark navy background, with a golden ribbon winding up the steps to a glowing golden cube on the top step."
tags: Python, Releases, Tooling, Packaging, Security
---

Our [November roundup](/blog/python-news-november-2026/) ended with Python 3.15 freshly released, 3.14 on its tenth bugfix release and the JIT compiler's future in doubt. November itself was quiet for releases and busy for decisions. The Steering Council accepted a new operator for Python 3.16, the new Packaging Council accepted its first PEP, and Astral's ty type checker reached 1.0 on 1 December. The 3.14.11 release we said was due on 1 December moved a week later. And PyPI saw another supply-chain attack, hidden in a kind of file that Python runs every time it starts.

This post covers what changed between early November and the first days of December 2026, and why it matters if you write Python. Every version number and date comes from a source listed at the end, and where something is undecided, we say so. For AI models and agents, see our companion post on [AI news for December 2026](/blog/ai-news-december-2026/). For PyTorch, JAX, Hugging Face and the other machine-learning libraries, see [the Python AI stack in late November 2026](/blog/python-ai-stack-november-2026/).

## Python 3.14.11 and 3.15.3 move to 8 December

Our November post quoted PEP 745: Python 3.14.11 on 1 December 2026. That date no longer holds. On 18 November, Hugo van Kemenade, release manager for both 3.14 and 3.15, moved 3.14.11 and 3.15.3 to Tuesday 8 December.

The reason is OpenSSL. Python's binary releases bundle their own copy, and OpenSSL had patch releases planned for 1 December. In the pull request that changed the schedule, van Kemenade wrote that the fixes were rated low and that he didn't think Python was exposed, "but we might as well update rather than waiting two months". OpenSSL published 3.5.10, 4.0.4 and 4.1.1 on 1 December as planned. He also plans to look at moving later releases to the second Tuesday of the month, closer to OpenSSL's rhythm. For now, 3.14.12 and 3.15.4 are scheduled for 2 February 2027.

So there was no CPython bugfix release in November. The newest are still 3.15.2 and 3.14.10, from 26 October: expedited security releases that make the `ssl` module reject certificate chains containing the keys of a compromised eMudhra intermediate certificate authority. The PSF's write-up of 5 November explains that the main fix was in `certifi`, with CPython's denylist (CVE-2026-115557) as a last resort.

## Python 3.16 alpha 2: what is in it so far

Python 3.16.0a2 came out on 10 November 2026, the second of seven planned alphas, with Savannah Ostrowski as release manager. Alpha 3 is due on 15 December, the first beta and feature freeze on 4 May 2027, and the final release on 5 October 2027. Alphas are for testing, not production.

The draft "What's New in Python 3.16" already has a useful list:

- **Richer regular expressions.** The `re` module gains set operations inside character classes (difference `[A--B]`, intersection `[A&&B]`, union `[A||B]`), nested sets, and Unicode property escapes such as `\p{...}`, so a pattern can ask for "any uppercase letter" in any script.
- **Faster UUIDs.** `uuid4()` and `uuid7()` now have C implementations, about 15 and 30 times faster than the pure-Python code in microbenchmarks.
- **Faster start-up** and less garbage collection work. `async for` over an async generator is about 30 percent faster on its benchmark, and `ast.parse()` about 16 percent faster with 52 percent less memory.
- **Friendlier errors.** When you type a keyword from another language, Python now suggests the right one (`match` for `switch`, `def` for `function`), explains `&&` and `||`, and spots a method that is missing `self`.

Some changes can break code, which is why alphas exist. Asyncio's event loop policy system and `asyncio.iscoroutinefunction()` are removed. `urllib.parse.urlsplit()` and `urlparse()` now raise `ValueError` straight away when a port is not a decimal number from 0 to 65535; our lesson on [parsing a URL](/learn/web/parsing-urls/) shows where that port comes from. If you depend on asyncio internals, our post on [asyncio from the inside](/blog/asyncio-from-the-inside/) explains what the event loop actually does.

On the build side, CPython can now be compiled for tvOS, watchOS and visionOS, though not as supported platforms under PEP 11, and iOS builds can be configured as free-threaded. That one interests us. Pythilo embeds CPython 3.14.10 from BeeWare's iOS support package (we explain how in [How real Python runs on an iPhone](/blog/how-python-runs-on-an-iphone/)), so 3.14.11 is the release that matters to the app right now. A free-threaded interpreter on iOS is something to study later, not a plan.

## PEP 824: Python 3.16 is set to get a ?? operator

The decision people will notice most came on 24 November. Writing for the Steering Council, Donghee Na said the council "has decided to accept PEP 824 on the condition that the `??=` operator is removed, leaving only the `??` operator in the proposal". In the council's view, `??` stands on its own as an explicit fallback for `None`, while `??=` doesn't improve readability enough, and there is no `or=` to match it either.

PEP 824 was written by Marc Mueller, sponsored by Guido van Rossum, and targets Python 3.16. `a ?? b` gives `a`, unless `a` is `None`, in which case it evaluates and gives `b`. Like `or`, it evaluates the right side only when needed. Unlike `or`, it doesn't treat 0, an empty string or an empty list as missing, and that difference is the whole point:

```python
# Runs today, on any Python 3
timeout = 0  # "no timeout", on purpose

print(timeout or 30)  # 30: 0 is lost
print(30 if timeout is None else timeout)
# 0: only None falls back

# With PEP 824 (3.16 at the earliest):
# print(timeout ?? 30)  # 0
```

We ran the first part on Python 3.14. The commented line is not valid Python yet. The implementation, python/cpython pull request 162548, was opened on 24 November and was still awaiting review at the time of writing. If it is merged before the beta on 4 May 2027, `??` will be in 3.16.

![Illustration: two thin lines of light cross a dark navy background. A blue sphere sits on the straight upper line; the lower line dips around an empty dashed circle and continues to a golden sphere.](/blog/python-news-december-2026/coalesce.webp "With PEP 824, a ?? b falls back to b only when a is None. Zero, an empty string or an empty list pass straight through.")

The idea is old. PEP 505 proposed "None-aware operators" in September 2015 and was deferred. PEP 824 takes only the narrowest part. The safe-navigation operators `?.` and `?[]` live in PEP 823, still a draft. If `None` as a value still feels slippery, our lesson on [None, the missing value](/learn/foundations/none-the-missing-value/) covers the basics that `??` builds on.

## Other PEP news from November

- **PEP 847 accepted.** On 23 November the Packaging Council accepted PEP 847, its first PEP since it was elected in September. Package indexes can now return errors as a standard JSON body (RFC 9457), so an installer can say that a package was blocked by an administrator, or why a login failed, instead of showing a bare status code. uv has supported it since 0.9.4; older pip and Poetry simply ignore the body.
- **PEP 852**, created on 2 November by Peter Bierma, would let C extensions write awaitable code through a new `PyAsync` object instead of building a coroutine type by hand.
- **PEP 671 is back.** Chris Angelico reopened late-bound argument defaults on 26 November: with `def f(a, hi=>len(a))`, the default is computed at each call. It would give a direct answer to the familiar trap where `def f(items=[])` shares one list between calls. No target version is set.
- **Still open:** PEP 851 (`list.discard()`) and PEP 848, Mark Shannon's proposal for a garbage collector that is both generational and incremental. It builds on the incremental collector that 3.14.5 reverted, as our November post described.

The 2027 Steering Council election is also under way. Nine candidates were nominated, and voting runs from 2 to 16 December under PEP 8108.

## The JIT: the deadline arrives without a final word

A recap: on 5 June 2026 the Steering Council stopped new JIT work on CPython's main branch and asked for an accepted Standards Track PEP within six months, or the JIT code would have to leave main. PEP 836 was the answer, and its authors withdrew it on 19 October, saying they lacked "the personal bandwidth to carry the current version forward".

Six months from 5 June is early December, so the deadline is now. As of 30 November we found no new formal statement from the council and no merged pull request removing the JIT, and the 3.16.0a2 release notes don't mention it. The clearest account remains LWN's report of 26 October, which expected removal from main fairly soon, so that any problems surface early in the 3.16 cycle. If work on it continues, it will be outside the main repository.

Two things are clear. The question is about the main branch, which becomes 3.16: when the council set the deadline, Thomas Wouters said it was "okay with the status quo for 3.15". And the deadline was never mechanical. Pablo Galindo Salgado called it "a first goal to anchor, not a bureaucratic deadline". We'll report the decision when there is one.

## Free-threading: small steps that add up

There was no new free-threading milestone in November. The build has been officially supported since 3.14, and no PEP proposes making it the default. The work goes on one bottleneck at a time.

A good example was merged on 26 November. Kumar Aditya rewrote the caches behind `isinstance()` and `issubclass()` checks against abstract base classes so that cached checks need no locking. Checks like `isinstance(x, Mapping)` are everywhere in libraries. In the measurements published with the change, a cached hit on the free-threaded build with eight threads went from 1,374 to 105 nanoseconds per call, about 13 times faster, and the normal build got faster too. If abstract base classes are new to you, see our lesson on [abstract base classes](/learn/deeper/abstract-base-classes/).

The change will reach users with Python 3.16. Our advice from last month stands: if you run CPU-bound code in threads, test it on `3.14t` or `3.15t`, and remember that code that was only accidentally safe under the GIL may stop being safe. Our lesson on [race conditions and locks](/learn/async/race-conditions-and-locks/) shows what that looks like.

## PyPI and packaging: provenance you can see

PyPI made two changes in November that every package author should know about.

**Redesigned project pages (6 November).** A new security tab shows, for each release and file, whether it has attestations: a *PyPI Publish* attestation proves the file came through a Trusted Publisher, and *SLSA Build Provenance* links it to a source commit and build. PyPI warns when provenance is incomplete, inconsistent within a release, changed since the previous release, or lost. A release without provenance isn't necessarily malicious, PyPI stresses, but a project that suddenly stops publishing attestations is worth a second look.

**Stricter checks on uploads (18 November).** PyPI now rejects source distributions in the old "V7" tar format and wheels with ZIP comments that could be mistaken for ZIP structures. The goal is to remove "parser differentials", where PyPI, a scanner and an installer read the same archive differently. Archives made by standard build backends should pass; if you pack them by hand, use pax-format tar.

The same class of bug turned up in uv. **uv 0.13.10** (24 November) fixes an advisory in which a crafted ZIP could make uv and pip install different file contents from the same bytes, both matching the same hash. It needs you to install an attacker's package in the first place, and Astral rates it low partly because PyPI's new checks block such archives, but upgrade anyway. Our lesson on [ZIP archives](/learn/data-formats/format-zip/) shows how the standard library reads a ZIP file's entries.

uv's other releases since our last post added CPython 3.16.0a2, preview support for `.venv` redirect files from the draft PEP 832, and more preview work on wheel variants. The latest, **0.13.12** on 1 December, moves uv's managed Pythons to OpenSSL 3.5.10. Elsewhere, **packaging 26.4** (23 November) dropped Python 3.9, and **Poetry 2.5.2** (21 November) stopped `poetry install` building an sdist before checking it against the lock file's hash. If `pyproject.toml` still feels like a black box, start with our lesson on [packaging and pyproject](/learn/tools/packaging-and-pyproject/).

## ty 1.0 and the type checkers

The biggest tooling news landed on 1 December: **ty 1.0.0**, Astral's type checker and language server, is out of beta, and Astral now recommends it for production. It comes with a versioning policy: patch releases only fix bugs, while minor releases may introduce new type errors. For CI, that means you can pin a minor version and expect patch upgrades not to add new type errors.

Astral's own numbers, from the release notes and Charlie Marsh's announcement:

- ty was the fastest checker on 16 of 18 command-line benchmark projects: 1.46 times faster than Pyrefly and 3.56 times faster than Zuban (geometric mean).
- It passes 95 percent of the test files in Python's typing conformance suite, up from 29 percent at the beta, against 57 percent for mypy. Astral itself calls the suite "an imperfect proxy" for real-world correctness.
- It has built-in support for Pydantic, Django, attrs and pytest, can apply fixes (`--fix`), and has diagnostic baselines in preview, which make adopting it on a large existing codebase much easier.
- It is the default type checker at OpenAI, which Astral joined in March. In a November audit of 25,000 packages, 11.6 percent of repositories that use a type checker used ty, behind mypy and Pyright.

![Illustration: a branching tree of small nodes on a dark navy background, split by a vertical beam of light; the nodes left of the beam glow golden yellow and those to the right are still cobalt blue.](/blog/python-news-december-2026/type-check.webp "A type checker works through a program's web of definitions and uses, one node at a time. ty and Pyrefly now do it fast enough to run on every save.")

Meta's **Pyrefly 1.5.0** (18 November) claims to pass all 146 test files in the same suite, and checks 40 percent faster than 1.4.1 with 9 percent less memory. Read its behaviour changes before upgrading: `pyrefly check` now prints warnings by default, and some names in annotations now resolve in the enclosing class body first, which can surface new errors. The independent **Zuban** checker reached 0.11.0 on 26 November, and mypy's latest release is still 2.4.1, from 28 October. **Ruff** had three quiet releases (0.17.4 to 0.17.6) with fixes, speed-ups and new preview rules.

Speed and conformance figures come from the projects themselves, so treat them as claims to test on your own code. Our lessons on [type hints as documentation](/learn/clean-code/type-hints-as-documentation/) and [typing](/learn/deeper/typing/) are a good start if your code has few annotations yet.

## Security: a credential stealer in a .pth file

On 17 November two malicious versions of `agent-framework`, the Python package of Microsoft's Agent Framework, were uploaded to PyPI: 1.26.1 at 20:35 UTC and, after that was removed, 1.26.2 at 21:08 UTC. Lidor Machluf of Upwind Security reported on the project's issue tracker that the release was not built from the repository, most likely because an upload credential had been compromised. Both were removed within about an hour, and 1.26.0 is clean. According to Orca Security's analysis, the payload collected environment variables, Azure and GitHub Actions tokens, and files such as `.netrc`, `pip.conf` and `.env`.

The delivery method deserves attention. The wheels added a `.pth` file to `site-packages` containing a line that starts with `import`. Python's `site` module executes such lines every time the interpreter starts, so the payload ran in every Python process in that environment, even one that never imported the package. This script lists such lines in your own environment:

```python
# Which .pth files run code at start-up?
import site
from pathlib import Path

IMPORT = ("import ", "import\t")
dirs = site.getsitepackages()
dirs.append(site.getusersitepackages())
for d in dirs:
    for p in Path(d).glob("*.pth"):
        txt = p.read_text(errors="ignore")
        for line in txt.splitlines():
            if line.startswith(IMPORT):
                print(p.name, line[:30])
```

It uses only the standard library; we tested it on Python 3.14 in an environment with one planted file. PEP 829 acknowledges valid uses for these lines, so a hit is a reason to look, not proof of an attack. That PEP, part of Python 3.15, adds explicit `.start` files for start-up code and phases out `import` lines in `.pth` files: they keep working through 3.17 and are expected to be ignored from 3.18. Until then, installing a package means trusting it to run code in every Python process. Our lesson on [virtual environments](/learn/tools/virtual-environments/) shows how each project gets its own `site-packages`, which limits what one bad package can reach.

![Illustration: a row of translucent blue boxes on a conveyor of light under a fan of blue scanning lines; a thin golden thread runs from the base of one box to a dark keyhole.](/blog/python-news-december-2026/supply-chain.webp "A malicious release can look exactly like the real one. Provenance, cooldowns and pinned workflows are ways of noticing the one box that is different.")

Three more security items from November:

- **GitHub's trigger change.** The PSF reported on 18 November that GitHub would block the `pull_request_target` workflow trigger by default in public repositories from 2 December. That trigger runs with write access and secrets, and played a part in the Ultralytics compromise of 2024 and in the chain behind the LiteLLM and Telnyx releases in March 2026.
- **The PSF security roadmap** (30 November) sets four priorities: sustainable malware removal on PyPI, recovery from a compromise of PyPI or python.org, vulnerability handling (the Python Security Response Team now triages about four times as many reports as a year ago), and post-quantum cryptography, with a PEP aimed at the 3.16 feature window.
- **Astral's checklist** (23 November) includes pinning GitHub Actions to commit hashes, Trusted Publishing behind an approval step, and a dependency cooldown, which in uv is `exclude-newer = "3d"`. The `agent-framework` releases above were gone within an hour; a three-day cooldown would have skipped them entirely.

Django users should note two rounds of security releases. On 3 November, Django 6.1.3, 6.0.10 and 5.2.19 fixed six issues. On 2 December, 6.1.4, 6.0.11 and 5.2.20 fixed seven more, two rated high, including a possible SQL injection in `range` and `in` lookups. Upgrade. Our lesson on [INSERT and placeholders](/learn/sqlite/sqlite-placeholders/), from the new SQLite course, shows why parameters, not string formatting, keep SQL injection out of your own code.

## Libraries outside machine learning

- **HTTPX 0.29.0** (26 November), the first release since December 2024, raises the minimum Python version to 3.10 and makes `FunctionAuth` public. Our lesson on [sharing one async client](/learn/fastapi-httpx/httpx-async/) covers the HTTPX client most code relies on.
- **Celery 5.7.0** (5 November) focuses on more reliable chains, groups and chords, worker recovery after broker disconnections, and scheduling across daylight-saving changes. Python 3.10 is now the minimum.
- **cryptography 51.0.0** (dated 1 December) deprecates DSA entirely, builds its wheels with OpenSSL 4.1.1, and requires CFFI 2.1.1 or newer on Python 3.15.

## The community

The saddest news of the month came on 11 November, when Guido van Rossum announced that Tim Peters had died on 15 July 2026. Tim wrote the Zen of Python, designed Timsort, the sorting algorithm behind Python's lists that Java and Android later adopted, and wrote the first version of `doctest`. Replies in the memorial thread remember a patient, funny and generous mentor. Every Python programmer has used his work, usually without knowing it. Our post [Big O you can count](/blog/big-o-you-can-count/) counts Timsort's comparisons and shows why an already sorted list costs only n − 1 of them.

On 30 November Steve Dower announced that he is stepping away from CPython at the end of 2026, and leaving Microsoft. He spent about twelve years improving Python on Windows, including two complete rewrites of its installer, and served on the release team and the Python Security Response Team. He was also a co-author of PEP 505, the 2015 proposal that PEP 824 has now partly carried over the line.

Also from November:

- **PyCon US 2027** will be in Long Beach, California, from 12 to 18 May 2027. The call for proposals opened on 17 November and closes on 19 December.
- **PSF grants are back**, in two funding rounds a year. The next round, capped at $125,000, takes applications from 14 December to 4 January for events between May and September 2027.

## What to do now

- **Upgrade uv** to 0.13.10 or later, and **Django** to 6.1.4, 6.0.11 or 5.2.20.
- **Look for `agent-framework` 1.26.1 or 1.26.2** in lock files, caches, images and mirrors. If either was installed, rotate that machine's credentials.
- **Plan for 3.14.11 and 3.15.3 on 8 December**, not 1 December.
- **Test on 3.16.0a2**, especially code that uses asyncio policies or unusual URL ports. Alpha 3 follows on 15 December.
- **Audit your GitHub Actions** for `pull_request_target`, pin actions to commit hashes, and publish with Trusted Publishing.
- **Give ty 1.0 or Pyrefly 1.5 an afternoon** on a real project, with a baseline so existing errors don't block you.

## Sources

- [Python downloads and release list](https://www.python.org/downloads/), python.org
- [PEP 745](https://peps.python.org/pep-0745/) and [PEP 790](https://peps.python.org/pep-0790/), the 3.14 and 3.15 release schedules, and [the pull request that moved them](https://github.com/python/peps/pull/5238)
- [OpenSSL releases](https://github.com/openssl/openssl/releases), GitHub
- [Python 3.15.2, 3.14.10, 3.13.18, 3.12.16 and 3.11.18 are out](https://blog.python.org/2026/10/python-3152-31410-31318-31216-31118/), Python Insider
- [How the Python ecosystem responded to the eMudhra intermediate compromise](https://pyfound.blogspot.com/2026/11/how-python-ecosystem-responded-to.html), PSF blog
- [Python 3.16.0a2 release page](https://www.python.org/downloads/release/python-3160a2/), [PEP 826](https://peps.python.org/pep-0826/) and the draft [What's New in Python 3.16](https://docs.python.org/3.16/whatsnew/3.16.html)
- [PEP 824: None-coalescing operators](https://peps.python.org/pep-0824/), [the Steering Council's decision](https://discuss.python.org/t/pep-824-none-coalescing-operators/109161/93) and [the implementation pull request](https://github.com/python/cpython/pull/162548)
- [PEP 505](https://peps.python.org/pep-0505/) and [PEP 823](https://peps.python.org/pep-0823/)
- [PEP 847](https://peps.python.org/pep-0847/), [PEP 852](https://peps.python.org/pep-0852/), [PEP 848](https://peps.python.org/pep-0848/) and [PEP 851](https://peps.python.org/pep-0851/)
- [PEP 671 discussion](https://discuss.python.org/t/pep-671-syntax-for-late-bound-function-argument-defaults/110297), discuss.python.org
- [PEP 8108: 2027 Term Steering Council election](https://peps.python.org/pep-8108/)
- [The Steering Council's JIT announcement](https://discuss.python.org/t/an-announcement-from-the-steering-council-regarding-the-jit-project/107638), discuss.python.org, and [Python's experimental JIT to be removed](https://lwn.net/Articles/1102102/), LWN.net
- [Core Dispatch #13](https://coredispatch.xyz/editions/13), covering 6 to 30 November 2026
- [Lock-free cache implementation for ABCMeta](https://github.com/python/cpython/pull/162361), python/cpython
- [PyPI's redesigned project pages](https://blog.pypi.org/posts/2026-11-06-ui-updates-complete/) and [stricter checks for uploaded distributions](https://blog.pypi.org/posts/2026-11-18-stricter-checks-for-uploaded-sdists/), PyPI blog
- [uv releases](https://github.com/astral-sh/uv/releases) and [advisory GHSA-vjvj-3m3f-fgmm](https://github.com/astral-sh/uv/security/advisories/GHSA-vjvj-3m3f-fgmm), GitHub
- [PEP 832: Virtual environment discovery](https://peps.python.org/pep-0832/)
- [packaging 26.4](https://github.com/pypa/packaging/releases/tag/26.4) and [Poetry 2.5.2](https://github.com/python-poetry/poetry/releases/tag/2.5.2), GitHub
- [ty 1.0.0 release notes](https://github.com/astral-sh/ty/releases/tag/1.0.0) and [ty 1.0](https://astral.sh/blog/ty-1.0), Astral blog
- [Pyrefly 1.5.0](https://github.com/facebook/pyrefly/releases/tag/1.5.0), [Zuban](https://github.com/zubanls/zuban/releases) and [Ruff](https://github.com/astral-sh/ruff/releases) releases, GitHub, and [mypy on PyPI](https://pypi.org/project/mypy/)
- [agent-framework 1.26.1 on PyPI is malicious](https://github.com/microsoft/agent-framework/issues/10411), microsoft/agent-framework, and [Orca Security's analysis](https://orca.security/resources/research/microsoft-agent-framework-pypi-supply-chain-attack-versions-1-26-1-and-1-26-2-steal-cloud-credentials/)
- [PEP 829: Package Startup Configuration Files](https://peps.python.org/pep-0829/)
- [De-fanging dangerous triggers in GitHub Actions](https://pyfound.blogspot.com/2026/11/de-fanging-dangerous-triggers-in-github.html) and [the PSF security roadmap](https://pyfound.blogspot.com/2026/11/psf-security-roadmap-2027.html), PSF blog
- [Securing Python projects from supply-chain attacks](https://astral.sh/blog/securing-from-supply-chain-attacks), Astral blog
- Django security releases of [3 November](https://www.djangoproject.com/weblog/2026/nov/03/security-releases/) and [2 December](https://www.djangoproject.com/weblog/2026/dec/02/security-releases/)
- [HTTPX changelog](https://github.com/encode/httpx/blob/master/CHANGELOG.md), [Celery 5.7.0](https://github.com/celery/celery/releases/tag/v5.7.0) and [cryptography changelog](https://cryptography.io/en/latest/changelog/)
- [In memoriam: Tim Peters](https://discuss.python.org/t/in-memoriam-tim-peters-1952-2026/110028) and [Steve stepping away](https://discuss.python.org/t/steve-stepping-away/110381), discuss.python.org
- [PyCon US 2027](https://us.pycon.org/2027/) and its [proposal guidelines](https://us.pycon.org/2027/speaking/guidelines/)
- [Reopening the PSF Grants Program](https://pyfound.blogspot.com/2026/11/reopening-psf-grants-program-with-twice.html), PSF blog
- Pythilo's own runtime version: the project's README and status notes
