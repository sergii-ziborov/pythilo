---
title: "The Python AI stack in November 2026: JAX 0.12, vLLM 0.34, pandas 3.1"
description: "What changed in Python's AI libraries in October and November 2026: JAX 0.12, Polars 2.0, pandas 3.1, Transformers 5.24, vLLM 0.34, the SDKs and MCP."
date: 2026-11-30
updated: 2026-12-02
author: Pythilo
cover: /blog/python-ai-stack-november-2026/cover.png
coverAlt: "Abstract illustration: seven translucent blue diamond-shaped layers stacked one above another on a dark navy background, joined by thin golden vertical threads, with small blue and golden cubes resting on some layers and a golden point of light at the top."
tags: Machine learning, PyTorch, LLMs, Python
---

Building with AI in Python mostly means working with libraries. In October and November 2026, nearly every layer of that stack shipped something that changes how you install it, configure it or call it. JAX 0.12 raised its CPU baseline. Polars 2.0 switched to a streaming engine. Hugging Face Transformers renamed its KV cache argument. vLLM 0.34 now sizes its own memory. And the model-provider SDKs moved to a new HTTP client, with Anthropic's also dropping the sampling parameters.

This post picks the nine changes that matter most in practice: what you get, what breaks, and what to upgrade first. It starts where our [PyTorch news from early November](/blog/pytorch-news-november-2026/) left off, at PyTorch 2.15. The models themselves are in [AI news for December 2026](/blog/ai-news-december-2026/), and CPython, PEPs and packaging are in [Python news for December 2026](/blog/python-news-december-2026/). Every version and date below comes from a release note, changelog or PyPI listing linked at the end.

## The nine changes at a glance

1. **ExecuTorch 1.6** runs exported models without PyTorch installed, and PyTorch 2.16 is due on 22 December.
2. **JAX 0.12** needs an AVX2 CPU, always uses Shardy and makes Pallas public.
3. **Polars 2.0** streams lazy queries by default, and **pandas 3.1** reads large CSV files in parallel.
4. **Transformers 5.21 to 5.24** add one export API and rename `past_key_values` to `cache`.
5. **PEFT 0.22 and TRL 1.18 and 1.19** make tensor-parallel LoRA and asynchronous GRPO first-class.
6. **vLLM 0.32 to 0.34** size the KV cache from free memory and move to PyTorch 2.14 and CUDA 13.
7. **Anthropic's SDK 2.0 and google-genai 3.0** change API defaults, on top of a move to httpx2.
8. **MCP for Python**: SDK 2.3 and FastMCP 4.2 build on the July protocol revision.
9. **Python 3.15 wheels** cover most of the numerical stack, but not yet the inference servers.

## PyTorch after 2.15: ExecuTorch 1.6 and the road to 2.16

PyTorch 2.15 came out on 28 October, and the core library has been quiet since. Its release table pencilled in a 2.15.1 patch for November, but none had been published by the end of the month. The work has moved on: a `release/2.16` branch exists, and the plan puts the 2.16 branch cut on 30 November and the release on 22 December 2026.

ExecuTorch, now part of PyTorch core, released 1.6.0 on 12 November. For Python developers the headline is a **torch-free Python runtime**: you can run an exported `.pte` program on NumPy arrays, raw buffers or DLPack inputs without PyTorch installed. A small inference service, or a test that checks an exported model, becomes much lighter to install.

The rest of 1.6, in short:

- Python 3.15 and PyTorch 2.15 are supported, and Python 3.10 is dropped.
- CUDA 13.4 wheels are added, and the CUDA 12.6 and 13.0 wheels are dropped.
- LLMs on CUDA and MLX get batched serving, prefix caching and DFlash speculative decoding.
- A TensorRT backend arrives in beta, and on Apple hardware there is a batched MLX KV cache and palletization for Core AI.

If you already export with `torch.export`, 1.6 is a straightforward upgrade apart from the CUDA wheels. Our lesson on [exporting a model](/learn/ml/torch-export/) walks through the first half of that path.

## JAX 0.12: Shardy only, an AVX2 baseline and public Pallas

JAX 0.12.0 came out on 19 October and 0.12.1 on 18 November. Together they carry more breaking changes than a typical JAX release.

What breaks:

- **CPU baseline.** On x86-64, `jax` and `jaxlib` now need a Haswell or newer CPU, with AVX2 and FMA. Older machines need a source build.
- **NumPy 2.2 or newer** is required. Python 3.11 was already dropped in 0.11.0, in July.
- **Shardy only.** 0.12.1 removes the legacy GSPMD partitioner. Custom partitioning rules that only implement the old GSPMD callbacks now raise `NotImplementedError`.
- **Captured constants.** Large arrays captured from outside a jitted function are now passed to the compiled executable as inputs, not embedded in it. `JAX_USE_SIMPLIFIED_JAXPR_CONSTANTS=False` restores the old behaviour for now, and executables serialized by 0.12.0 or earlier won't load in 0.12.1.
- **GPU memory.** Unless you set `XLA_CLIENT_MEM_FRACTION`, JAX now preallocates 75 percent of GPU memory and lets the pool grow past that. Set it to `0.75` to keep the old fixed limit when JAX shares a GPU.

What you get:

- **Pallas is public.** Its kernel-writing APIs import as `jax.pallas`, and `jax.experimental.pallas` imports keep working.
- `jax.grad` takes `with_logs=True` to return values logged during the backward pass.
- `jax.nn.scaled_dot_general` accepts the 4-bit `'mxfp4'` format.
- `jax.nn.softmax` uses a custom derivative rule by default, which saves memory and is more stable when you differentiate through it.

jaxlib 0.12.1 publishes wheels for Python 3.12 to 3.15, including the free-threaded 3.14t and 3.15t. Flax, the neural network library most JAX users train with, released 0.12.11 and 0.12.12 at the end of October, mostly fixes to its NNX API.

## Polars 2.0 and pandas 3.1: the data layer moves

Most models are fed by a DataFrame somewhere, so October's two big DataFrame releases matter to machine learning code even if it never touches a GPU.

**Polars 2.0.0** came out on 6 October, with 2.1.0 and 2.2.0 since. Calling `collect()` on a `LazyFrame` now runs the streaming engine, which can spill to disk: out-of-core processing is on by default, starts at about 80 percent of RAM and has a 64 GB default disk budget.

The catch is row order. The streaming engine doesn't guarantee it for operations that don't need it, including `join`, `group_by` and `unpivot`. A pipeline that relied on group-by order to line features up with labels can now give different results without an error. Ask for order with `maintain_order=True` or a sort. While you test, `collect(engine="in-memory")` or `POLARS_ENGINE_AFFINITY=in-memory` brings back the old engine. The upgrade guide lists the rest, such as `cut()` and `qcut()` giving way to `bin_intervals()` and `bin_quantiles()`.

**pandas 3.1.0** followed on 22 October, with 3.1.2 on 30 November. It adds `DataFrame.select()`, which takes column names, `pd.col()` expressions and named computed columns, and `DataFrame.filter()` now accepts a boolean mask through a new `cond` argument. `read_csv()` is typically two to three times faster single-threaded than in 3.0, and local, uncompressed files of 5 MB or more are now read in parallel. The new `mode.max_threads` option defaults to the number of available CPUs, capped at 6. Set it to 1 if pandas runs inside something that already parallelizes, such as a data loader with its own workers.

Here are both in a few lines. It needs pandas 3.1 and Polars 2.0 or newer; we ran it with pandas 3.1.2 and Polars 2.2.0.

```python
import pandas as pd
import polars as pl

df = pd.DataFrame({"run": ["a", "b", "c"], "loss": [0.42, 0.31, 0.57], "steps": [900, 1200, 800]})

# pandas 3.1: select columns, including computed ones, then filter rows by a mask
best = (
    df.select("run", "loss", loss_per_kstep=pd.col("loss") / (pd.col("steps") / 1000))
      .filter(pd.col("loss") < 0.5)
)
print(best)

# Polars 2.0: collect() runs on the streaming engine, so ask for order explicitly
lf = pl.LazyFrame({"run": ["a", "b", "c", "a"], "loss": [0.42, 0.31, 0.57, 0.40]})
per_run = lf.group_by("run", maintain_order=True).agg(pl.col("loss").min())
print(per_run.collect())                      # streaming engine
print(per_run.collect(engine="in-memory"))    # the 1.x engine, for comparison
```

pandas 3.1 also deprecates `inplace=` on methods such as `drop`, `rename` and `sort_values`, needs NumPy 2.0.2 or newer, and writes HDF5 tables that 3.0 can't read. If your features come from time-stamped data, the [point-in-time join Lab](/labs/asofjoin/) shows why row alignment deserves a test of its own. NumPy itself stayed on 2.5, with patch releases 2.5.4 (10 October) and 2.5.5 (15 November).

## Transformers 5.21 to 5.24: exporters and one name for the cache

Hugging Face Transformers released 5.21.0 (26 October), 5.22.0 (29 October), 5.23.0 (13 November) and 5.24.0 (21 November). Most of the notes describe new model architectures, which the [AI news post](/blog/ai-news-december-2026/) covers from the model side. Three library changes matter more for code you already have.

**One export API (5.23).** Every export now returns an `ExportedModel`, which you call like the original model, push to the Hub, and load back on the backend's own runtime. The same API covers PyTorch's Dynamo export, ONNX Runtime, OpenVINO and ExecuTorch. In the release notes' benchmark on EmbeddingGemma 2, ONNX Runtime with TensorRT ran 7.6 times faster than eager PyTorch and 1.4 times faster than `torch.compile` on an A100. The old `output_path` options are replaced by `save_pretrained`.

**`past_key_values` becomes `cache` (5.24).** Attention models called their KV cache `past_key_values`, while Mamba-style models called it `cache_params`. Both are now `cache`, in `forward`, in `generate` and in model outputs. The old names still work with a deprecation warning, in `forward` until v5.40.0 and in `generate` until v6.0.0. Custom `Cache` subclasses that override `update` must accept a new `kwargs` argument, and 5.24 requires PEFT 0.22. If you wrote your own decoding loop, as our lesson on [decoding with an offset-aware KV cache](/learn/transformer-engineering/pt-torchkv/) does, this is the rename to search for.

**Lower precision.** 5.21 adds an FP8 backend to `QuantizedCache`, enabled with `cache_implementation="quantized"` and `cache_config={"backend": "fp8"}`. 5.22 makes FP8-quantized models trainable with adapters such as LoRA, and cuts the peak memory of the mixture-of-experts backward pass from about 28.9 GiB to 2.8 GiB at 8k tokens. Our lesson on [quantization](/learn/ml/quantization/) explains what a smaller number format keeps and what it throws away.

One more change landed on 1 December, just after this post's period. In 5.25.0, `from_pretrained` loads optimized Hub kernels for layers such as RMSNorm and RoPE by default. Pass `use_kernels=False` when you need to compare numbers with an earlier run.

## Fine-tuning: PEFT 0.22, TRL 1.18 and 1.19, datasets 5.2

**PEFT 0.22.0** (19 November) concentrates on tensor parallelism and FSDP2: LoRA supports the `embedding_colwise` plan, and saving, merging and resuming work on sharded models. It adds the PaCA method, the Astra and NoRA initializations for LoRA, and `model.print_healthcheck()`, which reports adapter state, dtypes and trainable parameters. Two things can break. PEFT now needs Python 3.11, and `modules_to_save` matches whole module names, so `["classifier"]` no longer also catches `other_classifier`. The next version will be 1.0, with a release candidate first. If LoRA is new to you, our [LoRA lesson](/learn/llm/lora/) and the [LoRA Lab](/labs/torchlora/) build an adapter from scratch.

**TRL** released 1.16 to 1.19 between 15 October and 25 November. The biggest change is in 1.18: `AsyncGRPOTrainer` is now a stable trainer, imported with `from trl import AsyncGRPOConfig, AsyncGRPOTrainer`. It separates generation from training. A background worker streams completions from a vLLM server and scores them, while the training loop takes them from a queue and sends new weights back over NCCL every few steps. The old experimental import path works, with a `FutureWarning`, until TRL 2.0. Our lesson on [grouped advantages and the clipped GRPO objective](/learn/alignment-engineering/research-torchgrpo/) builds the loss it optimizes.

TRL 1.19 makes packed supervised fine-tuning with SDPA about twice as fast, and `SFTTrainer` now adds a missing end-of-turn stop token, so fine-tuned models stop at the end of their turn.

**datasets 5.2.0** (9 November) adds fast streaming decoding for image, audio and video folders, and stops loading pickled pandas DataFrames, fixing CVE-2026-57845. That fix alone is a reason to upgrade.

## Inference servers: vLLM 0.32 to 0.34 and SGLang 0.5.23

![Abstract illustration: many thin streams of small blue squares enter from the left and converge on a dark square block divided into a grid of cells, some of them glowing gold; on the right, streams of small golden squares fan out again.](/blog/python-ai-stack-november-2026/serving.webp "An inference server batches many requests through one model and keeps each request's keys and values in a paged KV cache. How much memory that cache may take is what vLLM 0.34 changed.")

vLLM released 0.32.0 (18 October), 0.33.0 (2 November) and 0.34.0 (16 November), each with between 800 and 1,100 commits.

- **0.32** drops Python 3.10 and stops allowing every CORS origin by default.
- **0.33** moves to PyTorch 2.14.0 and publishes CUDA 13.0 builds only, so CUDA 12.9 is gone. It also removes Medusa and the MLP speculator.
- **0.34** changes how memory is planned. The KV cache is now sized from the memory actually free after CUDA graph capture and warm-up, not from an estimate, and `gpu_memory_utilization` defaults to 1.0. The release notes advise removing that setting from most configs, but also report decode latency per token rising 6 to 18 percent on some H200 models at a concurrency of 128. Opt out with `--gpu-memory-utilization 0.9`, and keep an explicit value if the GPU is shared. 0.34 also removes the old Model Runner V1, changes the default `--block-size` from 16 to 64, and requires `huggingface_hub` 2.0.

The practical consequence is about environments. vLLM 0.34.0 pins `torch==2.14.0` and `transformers<5.23.0`, and needs a Python older than 3.15, so it can't share a virtual environment with PyTorch 2.15 or Transformers 5.24. Keep serving and training apart. TRL 1.19 supports vLLM 0.34 and passes `--gpu-memory-utilization 0.9` in its documented commands, because the new default ran out of memory on the first weight sync.

To see why the KV cache dominates serving memory, the [KV-cache planner Lab](/labs/kvplanner/) does the arithmetic for grouped-query attention, and the [continuous batching project](/learn/ai-systems/project-batchproject/) simulates the kind of scheduler these servers are built around.

**SGLang** released 0.5.22 (19 October) and 0.5.23 (2 November). The first runs on Apple Silicon Macs through the standard PyTorch backend. The second adds an opt-in "Paged Experts" mode that runs mixture-of-experts models larger than GPU memory on a single consumer GPU, and serves LoRA adapters on FP8 and NVFP4 MoE models. Its PyPI wheels are Linux-only, for CPython 3.11 to 3.13. SGLang 1.0.0 reached PyPI on 1 December, too late to cover here. **llama-cpp-python** 0.3.38 (23 November) follows llama.cpp; PyPI has only its source distribution, so prebuilt wheels come from the project's own index.

## Model-provider SDKs: Anthropic 2.0, google-genai 3.0 and httpx2

Two SDK releases in this period changed defaults, and the major SDKs have all changed the HTTP library underneath.

**The move to httpx2.** HTTPX, the client these SDKs were built on, went without a release from December 2024 until late November 2026. In May 2026 Pydantic began maintaining it under a new name, httpx2, and the SDKs followed: OpenAI's in 3.0.0 (12 August), Anthropic's in 1.0.0 (20 August), `huggingface_hub` in 2.0.0 (24 September) and `google-genai` in 3.0.0 (5 November). The MCP SDK and Pydantic AI depend on it too. For most code nothing changes. It matters if you pass your own HTTP client or transport to an SDK, or catch transport exceptions such as `httpx.HTTPError`: those must now be httpx2 types. httpx2 also uses the operating system's certificate store by default, not `certifi`.

**Anthropic's SDK 2.0.0** (21 October) sends the new API version `2026-10-21` instead of `2023-06-01`. Under that version, a Messages request that includes `temperature`, `top_p` or `top_k` returns a 400 error, even at the default value, and the parameters are gone from the SDK's types. The migration guide says requests now sample with the defaults, including a temperature of 1.0. Claude 4.7 and later models accept only the defaults anyway, but on an older model such as Claude Sonnet 4.6, a request that lowered the temperature loses that effect. If you depend on a non-default value, the guide's options are to stop sending it or to keep that request on `2023-06-01`, which the 1.x SDK still sends. `MessageParam` is now a union of one type per role, so calling it as a constructor raises a `TypeError`; write messages as plain dicts. Our post on [temperature and beam search](/blog/decoding-temperature-beams/) shows what these parameters did to a model's choice of tokens.

**google-genai 3.0.0** (5 November) makes `v1` the default API version for the Gemini Developer API, instead of `v1beta`; Vertex AI clients aren't affected. The Live API, context caching and aliases such as `gemini-flash-latest` exist only on `v1beta`. To keep them, set `GOOGLE_GENAI_API_VERSION=beta` or pass `api_version='v1beta'` in `HttpOptions`.

Agent frameworks were steadier: LangGraph stayed on 1.2.x and Pydantic AI on 2.x. OpenAI's Agents SDK 1.0 is in alpha, published from 20 November through GitHub Releases only, while PyPI stays on 0.26.

## MCP for Python: SDK 2.3 and FastMCP 4.2

![Abstract illustration: a glowing golden circle in the centre, joined by straight thin lines of light to six blue geometric shapes around it, a cube, a cylinder, a hexagon, a triangle, a small grid and a sphere, each resting on a faint round platform.](/blog/python-ai-stack-november-2026/mcp-hub.webp "MCP puts tools behind a server with a standard interface, so one agent can reach many tools, and many agents can share one copy of each.")

The Model Context Protocol had its big change in the summer, and the Python libraries are still building on it. The `2026-07-28` revision, released on 28 July, made requests stateless, with no handshake, and stopped servers from calling clients mid-request: a tool now returns its question to the client instead. The official Python SDK 2.0.0 shipped the same day. It speaks the new revision while still serving older clients, renames `FastMCP` to `MCPServer`, and replaces v1's session plumbing with a single `Client` class. The 1.x line now gets only security and critical fixes, so pin `mcp>=1.28,<2` if you aren't ready.

In this period, **mcp 2.3.0** (2 October) requires `httpx2` 2.10 or newer, and rejects a tool with an invalid `x-mcp-header` annotation when it is registered, instead of letting new clients silently drop it. **FastMCP**, the higher-level framework, released 4.1 (8 October) and 4.2 (13 November). Built on the new revision, FastMCP 4 dropped server-initiated sampling and roots. Version 4.2 serves *skills* from the server: a `SkillCatalogProvider` publishes skill folders as resources, so every connected agent reads one copy and a deploy updates them all. It needs Python 3.11. Anthropic's 24 November announcement of skills over MCP, in the [AI news post](/blog/ai-news-december-2026/), is the client side of the same idea.

The security model hasn't changed: your code decides what a tool may do, not the model. Our [tool-calling lesson](/learn/ai/tool-calling/) and the [tool policy Lab](/labs/toolpolicy/) practise that boundary.

## Python 3.15 and free-threaded wheels across the stack

![Abstract illustration: seven parallel horizontal lanes of light run across a dark navy background, most of them cobalt blue and two of them golden, each carrying small square tiles that move side by side without crossing.](/blog/python-ai-stack-november-2026/free-threading.webp "Free-threaded Python lets threads run Python code in parallel, but only if every compiled package in the environment publishes a wheel built for it.")

Python 3.15.0 came out on 9 October. Seven weeks later, most of the numerical stack publishes wheels for it, including its free-threaded build, but the inference servers don't. This is what PyPI showed for the latest releases at the end of November:

- **PyTorch 2.15.0**: Python 3.11 to 3.15, plus free-threaded 3.14t and 3.15t. PyTorch's own table still calls 3.15t experimental.
- **NumPy 2.5.5 and SciPy 1.18.1**: 3.12 to 3.15, plus 3.14t and 3.15t.
- **pandas 3.1.2 and scikit-learn 1.9.1**: 3.11 to 3.15, plus 3.14t and 3.15t.
- **jaxlib 0.12.1**: 3.12 to 3.15, plus 3.14t and 3.15t.
- **ExecuTorch 1.6.0**: 3.11 to 3.15, with no free-threaded wheels.
- **vLLM 0.34.0**: 3.11 to 3.14.
- **SGLang 0.5.23**: Linux wheels for 3.11 to 3.13 only.
- **tokenizers 0.23.3**: a stable-ABI wheel plus a 3.14t wheel. **safetensors 0.8.0**: stable-ABI wheels only.

The last line matters for free-threading. Python's documentation says the free-threaded build doesn't support the stable ABI, so a package that ships only `abi3` wheels has no ready-made binary for 3.14t, and pip will try to build it from source. Before moving a training environment to 3.14t or 3.15t, check every compiled dependency, not just PyTorch and NumPy. Today, 3.13 is the one version every library in this list supports, 3.14 covers all of them except SGLang, and 3.15 is ready for data work.

The same wheel question decides what can run on an iPhone. Pythilo embeds CPython 3.14 and bundles NumPy, plus PyTorch 2.15 built from source for iOS and running on the CPU. pandas, SciPy, scikit-learn and ExecuTorch publish no iOS wheels for 3.14, so they aren't in the app. Its [machine learning course](/learn/ml/) is written for that set: tensors, autograd and real training loops, offline.

## What to upgrade and when

Upgrade now:

- **datasets 5.2**, for the CVE-2026-57845 fix.
- **pandas 3.1.x and NumPy 2.5.5.** Both are low risk. Run your tests with warnings visible to catch the `inplace` deprecations.
- **PEFT 0.22 together with Transformers 5.24**, since 5.24 requires it.

Upgrade after a test run:

- **Polars 2.0.** Compare each pipeline's output with `engine="in-memory"`, and add `maintain_order=True` wherever order matters.
- **Transformers 5.24.** Search your own code for `past_key_values` and `cache_params`.
- **JAX 0.12.1.** Check your CPUs for AVX2, decide how JAX should share GPU memory, and rebuild any serialized executables.
- **vLLM 0.34.** Remove `gpu_memory_utilization` unless the GPU is shared, watch decode latency, and give it its own environment.

Plan for:

- **Anthropic's SDK 2.x.** Remove `temperature`, `top_p` and `top_k`, then rerun your evaluations, since outputs may vary more than before.
- **google-genai 3.x.** Pin `api_version='v1beta'` if you use the Live API, context caching or the `-latest` aliases.
- **httpx2.** Update custom transports, client factories and exception handlers.
- **MCP servers on 1.x.** That line now gets only security and critical fixes.

Wait a little:

- **PyTorch 2.16** (planned for 22 December), **scikit-learn 1.10** (its first release candidate appeared on 1 December), **PEFT 1.0**, **SGLang 1.0** and Transformers 5.25's default kernels. Give each a week or two of patch releases before production.

None of this changes the ideas underneath. A KV cache is still a pair of tensors per layer, GRPO still weighs a normalized advantage by a clipped ratio, and a join still needs a key you can trust. When those ideas are clear, an upgrade is a checklist rather than a mystery. Our posts on [backpropagation by hand](/blog/backpropagation-by-hand/) and [attention in small Python](/blog/attention-in-small-python/) are good places to start.

## Sources

- [PyTorch releases](https://github.com/pytorch/pytorch/releases) and [RELEASE.md release cadence](https://github.com/pytorch/pytorch/blob/main/RELEASE.md), GitHub
- [ExecuTorch v1.6.0 release notes](https://github.com/pytorch/executorch/releases/tag/v1.6.0), GitHub
- [JAX changelog](https://docs.jax.dev/en/latest/changelog.html) (0.11.0 to 0.12.1) and [JAX releases](https://github.com/jax-ml/jax/releases), GitHub
- [Flax releases](https://github.com/google/flax/releases), GitHub (v0.12.11 and v0.12.12)
- [Release of Polars 2.0](https://pola.rs/posts/release-polars-2/), Polars blog, and the [Polars 2 upgrade guide](https://docs.pola.rs/releases/upgrade/2/)
- [Polars releases](https://github.com/pola-rs/polars/releases), GitHub (py-2.0.0 to py-2.2.0)
- [What's new in pandas 3.1.0](https://pandas.pydata.org/docs/whatsnew/v3.1.0.html) and [pandas releases](https://github.com/pandas-dev/pandas/releases), GitHub
- [NumPy 2.5.4](https://github.com/numpy/numpy/releases/tag/v2.5.4) and [2.5.5](https://github.com/numpy/numpy/releases/tag/v2.5.5) release notes, GitHub
- Transformers release notes, GitHub: [v5.21.0](https://github.com/huggingface/transformers/releases/tag/v5.21), [v5.22.0](https://github.com/huggingface/transformers/releases/tag/v5.22.0), [v5.23.0](https://github.com/huggingface/transformers/releases/tag/v5.23.0), [v5.24.0](https://github.com/huggingface/transformers/releases/tag/v5.24.0) and [v5.25.0](https://github.com/huggingface/transformers/releases/tag/v5.25.0)
- [PEFT v0.22.0 release notes](https://github.com/huggingface/peft/releases/tag/v0.22.0), GitHub
- TRL release notes, GitHub: [v1.18.0](https://github.com/huggingface/trl/releases/tag/v1.18.0) and [v1.19.0](https://github.com/huggingface/trl/releases/tag/v1.19.0)
- [datasets 5.2.0 release notes](https://github.com/huggingface/datasets/releases/tag/5.2.0), GitHub
- [huggingface_hub v2.0.0 release notes](https://github.com/huggingface/huggingface_hub/releases/tag/v2.0.0), GitHub
- vLLM release notes, GitHub: [v0.32.0](https://github.com/vllm-project/vllm/releases/tag/v0.32.0), [v0.33.0](https://github.com/vllm-project/vllm/releases/tag/v0.33.0rc3) and [v0.34.0](https://github.com/vllm-project/vllm/releases/tag/v0.34.0), and [vLLM on PyPI](https://pypi.org/project/vllm/)
- SGLang release notes, GitHub: [v0.5.22](https://github.com/sgl-project/sglang/releases/tag/v0.5.22) and [v0.5.23](https://github.com/sgl-project/sglang/releases/tag/v0.5.23), and [SGLang on PyPI](https://pypi.org/project/sglang/)
- [llama-cpp-python changelog and README](https://github.com/abetlen/llama-cpp-python), GitHub
- [HTTPX2 repository](https://github.com/pydantic/httpx2), GitHub, [httpx2 on PyPI](https://pypi.org/project/httpx2/), and [HTTPX 0.29.0](https://github.com/encode/httpx/releases/tag/0.29.0), GitHub
- [OpenAI Python SDK changelog](https://github.com/openai/openai-python/blob/main/CHANGELOG.md), GitHub (v3.0.0)
- [Anthropic Python SDK changelog](https://github.com/anthropics/anthropic-sdk-python/blob/main/CHANGELOG.md), GitHub (v1.0.0 and v2.0.0)
- [API versions](https://platform.claude.com/docs/en/api/versioning) and [Migrating to API version 2026-10-21](https://platform.claude.com/docs/en/api/migration-2026-10-21), Claude Platform documentation
- [google-genai v3.0.0 release notes](https://github.com/googleapis/python-genai/releases/tag/v3.0.0), GitHub
- [OpenAI Agents SDK v1.0.0-alpha.1](https://github.com/openai/openai-agents-python/releases/tag/v1.0.0-alpha.1), GitHub
- [MCP Python SDK v2.0.0](https://github.com/modelcontextprotocol/python-sdk/releases/tag/v2.0.0) and [v2.3.0](https://github.com/modelcontextprotocol/python-sdk/releases/tag/v2.3.0) release notes, GitHub
- [MCP specification releases](https://github.com/modelcontextprotocol/modelcontextprotocol/releases), GitHub (2026-07-28)
- FastMCP release notes, GitHub: [v4.0.0](https://github.com/PrefectHQ/fastmcp/releases/tag/v4.0.0) and [v4.2.0](https://github.com/PrefectHQ/fastmcp/releases/tag/v4.2.0)
- [Python support for free threading: C API extensions](https://docs.python.org/3.14/howto/free-threading-extensions.html), Python documentation
- Wheel tags and Python requirements on PyPI for [torch](https://pypi.org/project/torch/), [numpy](https://pypi.org/project/numpy/), [scipy](https://pypi.org/project/scipy/), [pandas](https://pypi.org/project/pandas/), [scikit-learn](https://pypi.org/project/scikit-learn/), [jaxlib](https://pypi.org/project/jaxlib/), [executorch](https://pypi.org/project/executorch/), [tokenizers](https://pypi.org/project/tokenizers/) and [safetensors](https://pypi.org/project/safetensors/), checked on 2 December 2026
- Pythilo's own runtime and package versions: the project's README and status notes
