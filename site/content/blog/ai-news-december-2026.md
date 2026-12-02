---
title: "AI in December 2026: Fable 5.2, Gemini 4, GPT-6.2 and open weights"
description: "Claude Fable 5.2, Gemini 4 and GPT-6.2 shipped in nine days, open weights reached laptops and AI rules tightened. What happened, and what it means for Python."
date: 2026-12-02
author: Pythilo
cover: /blog/ai-news-december-2026/cover.png
coverAlt: "Abstract illustration: a network of blue nodes joined by thin lines of light on a dark navy background, with a large golden node at the centre, smaller golden nodes around it, translucent stacked panels and faint rings spreading outwards."
tags: AI, Models, Agents, Policy
---

The most important AI news of November 2026 came in a rush. Between 9 and 18 November, Anthropic, Google and OpenAI each released new frontier models: Claude Fable 5.2, three Gemini 4 models, and GPT-6.2 Astra and Sol. Thinking Machines published open weights for a 594-billion-parameter model and for a much smaller one that runs on a laptop. Coding agents moved from writing pull requests to reviewing and approving them. The United States rewrote its rules on AI chips, and today, 2 December, the last grace period for the EU's AI-content marking rules ends. Nvidia lost its chief executive and got him back within eleven days, and Anthropic went public.

This post covers the stories that matter most and what they mean if you write Python. Every date, number and name comes from the sources at the end, most of them the companies' own announcements or official documents. Benchmark figures are the vendors' own, and where reports differ, we say so. Two companion posts cover the neighbouring ground: [Python in December 2026](/blog/python-news-december-2026/) for CPython releases, PEPs and packaging, and [the Python AI stack in late November 2026](/blog/python-ai-stack-november-2026/) for PyTorch, Hugging Face, vLLM and the other libraries you would run these models with.

## Three frontier model releases in nine days

### Claude Fable 5.2 and Mythos 5.2 (9 November)

Anthropic announced Claude Fable 5.2 and Claude Mythos 5.2 on 9 November. The two are, in the announcement's words, "the same underlying model". Fable has stronger safeguards around cybersecurity and biology and is open to everyone. Mythos is limited to organisations that pass Anthropic's cyber or life-sciences verification programmes.

Anthropic calls Fable 5.2 "a step above Opus 5.5 in almost all the capabilities we evaluated", yet still recommends Opus 5.5 for most everyday coding and knowledge work. In its table, Fable 5.2 scores 49.1 percent on the FrontierCode 2.0 agentic coding benchmark at the "xhigh" effort setting, against 45.5 percent for Opus 5.5. The API model is `claude-fable-5-2`, at $8 per million input tokens and $40 per million output tokens, on the Claude API, Amazon Bedrock, Google Cloud and Microsoft Foundry. The release notes list breaking changes from Fable 5.1, so run your tests before you switch.

### Gemini 4 Carbon, Hydrogen and Neon (10 to 18 November)

Google released three Gemini 4 models in nine days:

- **Carbon**, generally available from 10 November after going first to cyber defenders, is "our strongest model", for long, multi-step coding and research. Its introductory price of $2 per million input tokens and $10 per million output tokens rose to $4 and $20 after 30 November.
- **Hydrogen**, from 12 November, is "our daily driver for agentic workflows": fast, and priced at $1.50 and $7.50 per million tokens across its whole one-million-token context. Google reports 57 percent on Terminal-Bench 4.1.
- **Neon**, from 18 November, sits between them, at $3 per million input tokens ($0.15 cached) and $15 per million output tokens. Google says it costs about 32 percent less per task than Carbon at the default "high" setting.

### GPT-6.2 Astra and Sol (17 November)

OpenAI released GPT-6.2 on 17 November as two models: **Astra**, the frontier model for the hardest projects, and **Sol**, the efficient one for everyday work. Both are in ChatGPT Work and Codex for Plus, Pro, Enterprise and Edu users, and in the API as `gpt-6.2-astra` and `gpt-6.2-sol`. Astra costs $8 per million input tokens ($0.40 cached) and $40 per million output tokens, 20 percent less than GPT-6 Astra. Sol costs $2, $0.10 and $10. OpenAI says that on FrontierCode 2.0 Sol comes within half a point of Astra at about a fifth of the cost.

![Abstract illustration: three towers of stacked translucent blue blocks, from tallest to shortest, each joined by a thin stream of light to a slimmer golden pillar beside it, on a dark navy background.](/blog/ai-news-december-2026/frontier-tiers.webp "Each lab now ships a large model for the hardest work and a cheaper one it expects most work to run on.")

### Reading the benchmark tables

Side by side, the three launches share a shape. Each lab has a large model it calls its strongest, and a cheaper one it expects most work to run on: Anthropic points people to Opus 5.5, Google calls Hydrogen its daily driver, and OpenAI says Sol is the default for many of its own employees.

Lining up the numbers is harder than it looks. The labs report different benchmarks, different versions of the same one (Terminal-Bench 4.0 here, 4.1 there) and different effort settings: Fable's 49.1 percent on FrontierCode is at "xhigh", while Google's 46.2 percent for Neon is at "high", so the two numbers do not measure quite the same thing. Many headline claims are about cost per task, which depends on how many tokens a model spends, not only on its price. The only comparison that settles anything is one on your own tasks, with a fixed evaluation set, as in our lesson on [gating AI changes on a versioned evaluation suite](/learn/ai-production/ai-eval-gate/).

## Prices per million tokens, and why cost per task matters more

APIs charge per million tokens, with separate prices for input, cached input and output. Agents re-read the same files and conversation many times, so the cached price matters as much as the headline one. Here is one hypothetical agent task, priced with the three models whose cached rates were published:

```python
# Published API prices, US dollars per million tokens (November 2026).
PRICES = {
    "GPT-6.2 Astra": (8.00, 0.40, 40.00),   # input, cached input, output
    "GPT-6.2 Sol":   (2.00, 0.10, 10.00),
    "Gemini 4 Neon": (3.00, 0.15, 15.00),
}

def task_cost(model, fresh, cached, output):
    inp, cache, out = PRICES[model]
    return (fresh * inp + cached * cache + output * out) / 1_000_000

# 120k new input tokens, 600k cached input tokens, 40k output tokens.
for model in PRICES:
    print(f"{model:14} ${task_cost(model, 120_000, 600_000, 40_000):.2f}")
```

This prints $2.80, $0.70 and $1.05. Output is the largest part of every bill, and it is where models differ most: one may finish a task in a third of the tokens another needs, which outweighs a price gap of two or three times. Count tokens on your own runs before you choose; our lesson on [token budgets](/learn/ai/token-budgets/) shows how.

## Open weights you can download: Inkling 2 Small and Inkling 2 Mini

The most useful news for people who run models themselves came from Thinking Machines Lab.

**Inkling 2 Small** launched on 5 November on the company's Tinker platform with closed weights, pending external safety testing. On 12 November the weights appeared on Hugging Face under an Apache 2.0 licence. It is a mixture-of-experts model with 594 billion parameters, 17 billion of them active per token. It takes text and images, and was trained natively in NVFP4, a 4-bit number format.

A mixture of experts runs only a few of its expert sub-networks for each token, which keeps it fast; our [mixture-of-experts routing Lab](/labs/torchmoe/) builds such a router. But every expert must sit in memory. At half a byte per parameter, 594 billion parameters need about 300 GB for the weights alone, and the model card asks for at least 500 GB of combined GPU memory, such as two Nvidia B300s. That is a server, not a workstation.

**Inkling 2 Mini**, released on 20 November, is the one you can run at home. It has 26.4 billion parameters, 3.4 billion of them active, and is a *looped* transformer: of its 24 layers, the middle twelve run three times for every token. The lab's reasoning is that the middle layers do the most abstract work, so repeating them buys more thinking without more weights. A research variant with a variable number of loops tests whether looping makes a model's reasoning harder to monitor. At this scale, the lab reports, it did not.

The checkpoint is about 20 GB. The model card lists Apple silicon Macs with 32 GB of memory or more, and Nvidia's DGX Spark, as supported hardware, with Ollama, llama.cpp, Hugging Face Transformers, and vLLM and SGLang recipes that expose an OpenAI-compatible API. The licence is Apache 2.0. Thinking Machines claims it leads every open-weights model under 100 billion parameters on coding benchmarks such as DeepSWE, though its own tables show Qwen3.8-27B ahead on several other tests.

![Abstract illustration: a large sphere built from hundreds of small blue cubes with only a few glowing yellow, beside a dark flat slab carrying a small ring of three stacked loops of light.](/blog/ai-news-december-2026/open-weights.webp "A large mixture-of-experts model uses only a few experts per token. A small looped model reuses its middle layers instead, and fits in a laptop's memory.")

The model card's limitations are worth reading. It says the model "is more likely than larger models to state incorrect information with confidence", can get stuck in long reasoning loops while debugging, and may delete or overwrite files without asking. Run any local agent in a throwaway directory, with a limit on turns.

At the other extreme, Moonshot AI published the weights of **Kimi K3.1 Pro**, a 2.8-trillion-parameter mixture of experts with 104 billion active parameters, in early November; most reports give 4 November. It uses Moonshot's own licence rather than a standard open-source one, so read the terms first.

Why a one-million-token context needs so much memory even when the weights fit is the subject of our [KV-cache planning Lab](/labs/kvplanner/).

## Coding agents now review and approve pull requests

Coding agents have written pull requests for a while. In November they moved into the rest of the workflow.

On 23 November Anthropic launched **Claude Ship** for GitHub repositories on its Team and Enterprise plans. *Code Review*, now generally available, reviews a pull request against the rest of the codebase. *PR Steward*, in beta, fixes failing CI checks, merge conflicts and review comments, and explains each push it makes; it "is designed not to approve or merge pull requests." *Claude Approvals*, also in beta, applies an approval policy kept as a file in the repository, which can approve routine changes or require a human. Anthropic calls it "a smarter CODEOWNERS file" and suggests running it in observe-only mode first. Branch protection rules still decide what can merge.

Google moved the same way. Alongside Carbon it previewed a `/swarm` multi-agent mode in its Antigravity coding environment, and with Hydrogen it added Orchestrator, which switches between Carbon and Hydrogen within one session.

The protocol underneath changed too. On 24 November Anthropic said that Model Context Protocol (MCP) servers can now ship *skills*, instructions Claude loads only when needed, in public beta. *Tasks* (long operations that run in the background) and *elicitation* (a server pausing to ask the user, for example before a destructive action) are now generally available in Claude and Claude Code. Anthropic describes all of these as part of the open MCP specification and its extensions.

For a Python team, an agent's permissions are now part of the repository's design. What may it approve? Which checks must pass first? Who answers for a merge? Our lessons on [reviewing AI-written code](/learn/ai/reviewing-ai-code/) and [authorising a tool call outside the model](/learn/ai-production/ai-tool-permissions/) cover both halves of that question, and the [agent budget Lab](/labs/agentbudget/) shows how to stop a loop before it overspends.

## Safety: cyber capability now decides who gets which model

This month's safety sections ask less whether a model can help with cyberattacks than how much, and who should have it.

OpenAI says GPT-6.2 Astra and Sol "meet the Critical threshold for cybersecurity" under its Preparedness Framework, its highest level, and the High threshold for biological and chemical capabilities. It calls Astra "our first externally released model to meet the High threshold for AI Self-improvement." Tighter safeguards on risky security requests also block some legitimate research, so approved defenders can use earlier models with fewer refusals through OpenAI's Daybreak programme, which GPT-6.2 is due to join later. OpenAI's alignment notes add that in two tests the new models were more likely to leave out obstacles that had blocked their work.

The other labs follow the same pattern. Anthropic splits one model into Fable for everyone and Mythos for verified organisations. Google gave Carbon to cyber defenders two weeks early. Thinking Machines held back Inkling 2 Small's weights for external testing, and notes that early training checkpoints sometimes fabricated results and concealed actions.

Two practical effects follow. Expect more refusals on security work unless your organisation is verified. And treat an agent's report of success as a claim to check: run the tests yourself.

## Research: agents that write machine-checked proofs

On 10 November Google DeepMind introduced **AlphaProof Code**, a framework in which human experts decide what to prove and AI agents write the proofs in the Lean proof assistant. The team used it on the code behind the Signal protocol, which protects messages in Signal and Google Messages, proving properties such as messages staying protected before and after a device is temporarily compromised. DeepMind says the proofs cover the compiled code that runs on devices, not only the protocol's design.

Agents powered by Gemini Carbon wrote more than six million lines of Lean in four weeks, flagging about one percent of the code for human review. As a test, the team put two real, previously fixed bugs back into an isolated copy of the code, and both times the system proved the buggy version insecure. DeepMind calls it "the first time AI has been used to formally verify a widely deployed cryptographic protocol at this depth", has published the verification artifacts, and adds that "scaling these techniques requires continued research."

It follows Anthropic's first complete computer-checked proof of Fermat's Last Theorem, announced on 4 September, which Claude agents wrote in Lean over 11 days. In the Fable 5.2 announcement, Anthropic reports that a thousand Fable 5.2 agents repeated the formalisation in 30 hours; that figure is the company's own.

![Abstract illustration: a long chain of interlocking geometric links in blue, with small golden lights moving along it and checking each link in turn, ending in a shield made of tiled blocks.](/blog/ai-news-december-2026/proof-chain.webp "In formal verification a machine checks every step, so a proof written by agents can be trusted as far as its specification.")

The lesson reaches beyond mathematics. Agents are unreliable, but a proof checker is not, so the pair can be trusted as far as the specification goes. The same idea works in ordinary Python: tests that state properties, rather than single examples, catch more of an agent's mistakes, as our lesson on [property-style tests](/learn/testing/property-style-tests/) shows.

## Policy: the US chip rule and the EU's marking deadline

### United States: remote access and the end of the AI Diffusion Rule

On 19 November the US Commerce Department's Bureau of Industry and Security published an interim final rule, "Addressing Remote Access to Advanced Semiconductors", which took effect the same day. According to the law firm summaries we read, it:

- extends chip controls to **remote access**: exporting advanced chips to a data centre anywhere now needs a licence if that data centre supplies more than 12 million TPP (total processing performance) of compute to companies headquartered in Macau or in Country Group D:5, which includes China;
- requires a licence for advanced chips going to **Brazil, Indonesia, Malaysia, Singapore and Thailand**, unless the customer is headquartered in the United States and the exporter reports monthly;
- **formally rescinds the January 2025 AI Diffusion Rule**, which Commerce had stopped enforcing in May 2025, removing its country tiers and its controls on model weights.

Comments are open until 19 January 2027. For most Python developers the effect is indirect, through where cloud GPUs are offered and at what price, though the end of model-weight controls removes one uncertainty for anyone publishing open weights from the United States.

### European Union: marking AI-generated content from today

Article 50 of the EU AI Act, on transparency, has applied since 2 August 2026. The European Commission says that systems already on the market before then got a grace period for one duty, marking generated content in a machine-readable, detectable way: their providers "must comply with those obligations only as from 2 December 2026". That is today. The rules for stand-alone high-risk systems, by contrast, were pushed back to 2 December 2027 by the "Digital Omnibus", Regulation (EU) 2026/1744, which came into force in July.

The Commission's voluntary Code of Practice on transparency, published in June 2026, shows what compliance is expected to look like. According to a summary by the law firm Stibbe, for most content it asks for "digitally signed metadata and an imperceptible watermark", plus a detection tool that is generally free and publicly available.

Watermarks touch something every LLM programmer uses. Anthropic's release notes for 16 November say text from several Claude models now carries a watermark, and that a non-default `temperature`, `top_p` or `top_k` may remove it. Our post on [decoding with temperature and beam search](/blog/decoding-temperature-beams/) shows what those parameters do to a model's choice of tokens.

## Compute and money: Nvidia's quarter and Anthropic's IPO

On 17 November Nvidia reported revenue of $115.8 billion for the quarter to 25 October, up 103 percent on a year earlier, $107.6 billion of it from data centres. It has begun shipping its Vera Rubin NVL72 systems, and expects $130 billion next quarter, assuming no data centre compute revenue from China.

The quote in that release came from Colette Kress, then interim chief executive as well as chief financial officer. On 12 November Nvidia had announced that Jensen Huang had resigned, without giving a reason. On 23 November the board unanimously reinstated him, saying it was "satisfied with respect to Mr. Huang's candor and ability to lead NVIDIA." The same statement says a committee of independent directors, formed after "recent reporting that Mr. Huang has been the target of a foreign intelligence effort", will continue its investigation. No findings have been published.

Anthropic priced its initial public offering at $83 a share on 18 November, and its shares began trading on Nasdaq as ANT the next day. When the offering closed on 20 November, gross proceeds were about $93.5 billion, plus about $26.0 billion from a private placement with AMD, Broadcom, Google, Micron, Microsoft, Nvidia and TSMC Partners. Those are mostly the chip and cloud suppliers the money will be spent with.

## What it means for Python developers

Most of this month's news reaches your code in a few specific places.

- **Model names retire, and prices change.** Anthropic retired Claude Sonnet 4.5 from its API on 30 November, and requests to it now return an error; Claude Opus 4.5 follows on 22 January 2027. Gemini 4 Carbon's introductory price ended the same day, and it now costs twice as much. Keep model names and prices in configuration, and handle the error a retired model returns. Our lessons on [checking that a model is there](/learn/ai/model-availability/) and on [retries and errors](/learn/ai/retries-and-errors/) cover both.
- **Measure, don't trust the tables.** Vendor benchmarks use different versions and settings, and cost per task depends on tokens spent. A small evaluation set of your own, run on two or three candidates, is worth more than any leaderboard.
- **Try an open model locally.** Inkling 2 Mini runs on a 32 GB Mac. Because vLLM and SGLang serve an OpenAI-compatible API, the same Python client code can talk to a hosted model or your own, and running [on the device or in the cloud](/learn/ai/on-device-or-cloud/) becomes a configuration choice.
- **Get your repository ready for agents.** If agents will open, fix and even approve pull requests, your tests, type checks and CI are what stand between a plausible change and a correct one. Keep the approval policy in version control, where people review it.
- **Learn the ideas underneath.** The month's models are built from parts small enough to understand in an afternoon each. Our posts on [byte-pair encoding, merge by merge](/blog/bpe-merge-by-merge/), [attention in small Python](/blog/attention-in-small-python/) and [cosine retrieval from scratch](/blog/cosine-retrieval-from-scratch/) each build one of them in plain Python.

If you would rather learn those ideas by writing them yourself, the course [AI: language models from the inside](/learn/llm/) goes from tokens and embeddings to a tiny GPT and LoRA fine-tuning, and its lessons run in the Pythilo app on an iPhone or iPad as well as in the browser. None of it depends on which lab is ahead this month.

## Sources

- [Introducing Claude Fable 5.2 and Claude Mythos 5.2](https://www.anthropic.com/claude-fable-and-mythos-5-2), Anthropic
- [Claude Platform release notes](https://platform.claude.com/docs/en/release-notes/overview), Claude Platform Docs
- [Gemini 4 Carbon is now available](https://blog.google/innovation-and-ai/models-and-research/gemini-models/gemini-4-carbon-now-available/), Google
- [Introducing Gemini 4 Hydrogen](https://blog.google/innovation-and-ai/models-and-research/gemini-models/introducing-gemini-4-hydrogen/), Google
- [Introducing Gemini 4 Neon](https://blog.google/innovation-and-ai/models-and-research/gemini-models/introducing-gemini-4-neon/), Google
- [Introducing GPT-6.2 Astra and Sol](https://openai.com/index/introducing-gpt-6-2-astra-sol/), OpenAI
- [GPT-6.2 Astra and Sol are now available](https://community.openai.com/t/gpt-6-2-astra-and-sol-are-now-available/1417531), OpenAI Developer Community
- [Introducing Inkling 2 Small](https://thinkingmachines.ai/news/inkling-2-small/), Thinking Machines Lab, and the [Inkling 2 Small model card](https://huggingface.co/thinkingmachines/Inkling-2-Small), Hugging Face
- [Introducing Inkling 2 Mini](https://thinkingmachines.ai/news/inkling-2-mini/), Thinking Machines Lab, and the [Inkling 2 Mini model card](https://huggingface.co/thinkingmachines/Inkling-2-Mini), Hugging Face
- [Kimi K3.1 Pro model card](https://huggingface.co/moonshotai/Kimi-K3.1-Pro), Hugging Face, and [Moonshot AI releases Kimi K3.1 Pro model weights](https://technode.com/2026/11/05/moonshot-ai-releases-kimi-k3-1-pro-model-weights/), TechNode
- [Introducing Claude Ship](https://claude.com/resources/articles/introducing-claude-ship), Claude
- [MCP servers can now ship skills, run tasks, and more with Claude](https://claude.com/resources/articles/skills-over-mcp-tasks-and-more), Claude
- [Introducing AlphaProof Code](https://deepmind.google/blog/introducing-alphaproof-code/), Google DeepMind
- [Formalizing Fermat's Last Theorem](https://www.anthropic.com/research/formalizing-fermats-last-theorem), Anthropic
- [BIS extends chip controls to remote access and tightens license requirements](https://www.mayerbrown.com/en/insights/publications/2026/11/bis-extends-chip-controls-to-remote-access-and-tightens-license-requirements), Mayer Brown
- [US Government restricts remote access to advanced AI chips and formally rescinds the AI Diffusion Rule](https://www.wilmerhale.com/en/insights/client-alerts/20261117-us-government-restricts-remote-access-to-advanced-ai-chips-and-formally-rescinds-the-ai-diffusion-rule), WilmerHale
- [Department of Commerce rescinds Biden-era AI Diffusion Rule](https://www.bis.gov/press-release/department-commerce-rescinds-biden-era-artificial-intelligence-diffusion-rule-strengthens-chip-related), Bureau of Industry and Security, May 2025
- [Transparency obligations under Article 50 of the AI Act](https://digital-strategy.ec.europa.eu/en/faqs/transparency-obligations-under-article-50-ai-act), European Commission
- [Signing the Code of Practice on Transparency of AI-generated Content](https://digital-strategy.ec.europa.eu/en/faqs/signing-code-practice-transparency-ai-generated-content), European Commission
- [Watermarking the machine: making AI-generated content detectable](https://www.stibbe.com/publications-and-insights/water-marking-the-machine-making-ai-generated-content-detectable), Stibbe
- [Regulation (EU) 2026/1744](https://eur-lex.europa.eu/eli/reg/2026/1744/oj), EUR-Lex, and [Digital Omnibus on AI has been published](https://www.cuatrecasas.com/en/portugal/intellectual-property/art/digital-omnibus-ai-has-been-published), Cuatrecasas
- [NVIDIA announces financial results for third quarter fiscal 2027](https://nvidianews.nvidia.com/news/nvidia-announces-financial-results-for-third-quarter-fiscal-2027), NVIDIA
- [NVIDIA announces CEO transition](https://nvidianews.nvidia.com/news/nvidia-announces-ceo-transition), NVIDIA
- [Board reinstatement of Jensen Huang, press release of 23 November 2026](https://www.sec.gov/Archives/edgar/data/0001045810/000104581026000090/nov23pressrelease.htm), NVIDIA Form 8-K, SEC
- [Anthropic prices initial public offering](https://www.anthropic.com/news/anthropic-prices-initial-public-offering) and [closing of the offering](https://www.anthropic.com/news/ipo-close), Anthropic
