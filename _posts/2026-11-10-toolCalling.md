---
layout: post
title: 工具调用、Skills&MCP学习笔记
date: 2026-11-10 21:18:00
description: 本文整理了agent harness中工具调用的学习笔记。
tags: agent-harness
categories: technology-stack
citation: true
giscus_comments: true
toc: 
  sidebar: left
# thumbnail: assets/img/9.jpg   # 用于显示在文章列表中的缩略图
---

本文整理了agent harness中工具调用tool call/function calling的学习笔记，便于读者将工业级工具调用知识应用到实际项目中。其中所有代码参考位置均对应笔者fork仓库，而非项目原始仓库。

---

一次工具调用tool call，本质上不过是“另一段模型能预测的token序列”；模型并不需要长出什么新本领，它还是在做老本行：预测下一段文字，只不过这段文字不是给人看的答案，而是一段结构化的指令，写明了“我要调用哪个工具、传什么参数”
* 语言模型Language Model：只管token进、token出，它负责推理、决定“调哪个工具、传什么参”，生成那段tool call文本
* Harness框架/控制器：负责解析、校验、真正执行这个调用，再把执行结果作为“观察”喂回给模型

# 何时/为什么需要调用工具？
* 需要进行外部动作并且有产出：比如发邮件、写文件、上传一个记录，模型只能描述这些动作，但是只有工具才能执行动作
* 最新/外部数据：当前价格、今天天气、数据库的内容，任何训练数据之外的信息都需要一个工具来获取
* 结构化输出&使输出的形状有保证：比如需要有特定字段的JSON类来存储信息，而不是一大段文字，工具的参数Schema可以保证输出的结构化
* 和现实实体建立联系：数据库、内部API、文件系统，工具是自然语言请求和实现它们的系统之间的桥梁
* 不需要调用工具的情况：
  * 模型仅通过训练过程就可以回答：比如说总结、翻译、通识问题的回答不需要工具调用
  * 交互是一次性的Q&A，模型不需要有任何产出、也不需要执行/操作任何东西
  * 工具调用带来的延迟远远超过了一次回复的成本：每个工具调用都是一次额外的往返；对于轻量级任务，工具调用带来的开销可能超过任务本身

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/whyTools.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    工具的好处，但是只有当工具的收益超过延迟、成本、失败率和风险时，才去调用它
</div>

# 工具调用步骤
1. 定义与注入：应用将<mark>工具的名称、描述和参数Schema</mark>连同用户提示词一起，作为请求发送给模型
2. 模型决策与生成：模型分析上下文，判断是否需要调用工具。如果需要，它会<mark>生成一段结构化的调用指令tool_use block，明确指定要调用的工具名、唯一的id和对应的参数</mark>（例如 {"name": "get_weather", "arguments": {"city": "上海"}}）
3. 应用端执行：应用接收到这段tool_use指令后，解析出工具名和参数，然后在本地或通过API真正执行对应的函数或代码
4. 结果回传：应用将工具的执行结果作为一条新的消息<mark>tool_result block，追加回对话上下文中</mark> (在python中，上下文是一个list，所以直接append就可以；并且assistant的tool_use message和user返回tool_result message之间不可以插入任何其他信息，所以返回的user message中的其他文本信息必须放在所有tool_result的后面)；并且tool_result block中的tool_use_id需要和tool_use block中的id保持一致
   * 工具执行完的结果用一个role: “tool”的消息带上同一个tool_call_id 回来。这个配对在并行调用时尤其关键——好几个调用同时飞出去，全靠 ID 认领各自的结果。这里 Neubig 分享了一个血泪细节：有些头部大模型的 API，如果你的历史里有一个 tool call 没有配对的 tool result，它会直接判定 “这是非法历史”，拒绝再给你生成任何输出。实践中很常见的踩坑是：assistant 刚发起调用，你的程序突然崩了、没来得及写回结果，等你 resume，历史里缺了那个结果 — 大模型就罢工给你看
5. 模型生成最终回答：模型看到工具返回的结果tool_result后，结合这个新信息，生成最终的自然语言回复给用户

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/flow.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    工具调用的基本流程，以ReActLoop为例。在工具调用前，LLM往往会先回复用户它正在干什么，所以LLM的输出内容中不止有text类型的block，还有tool_use类型的block。如果有多个独立的工具调用请求，那么LLM生成的回复中会包含多个tool_use block并被循环处理、保存调用结果，程序需要在一个user message中返回当前请求中所有工具调用的结果，而不能是在分别的user message中分开返回tool_result
</div>

# 从函数到工具
一个库API (比如weather_lib.py里的get_weather(city, units))是进程内的、带类型的编程接口，调用方和函数在同一个进程里，Python直接提供名字、参数、类型、返回类型；但它还不能远程调用，要变成网络服务，还差地址、协议、序列化和鉴权，FastAPI把库函数一键绑成REST端点，FastAPI的好处在于：
* 鉴权：加个API key，没有key的人就调不了你的接口、可以保护你的私有数据
* 免费得到JSON Schema：整个API能被表达成一份OpenAPI描述、里面嵌着JSON Schema，这份描述可以原样喂给语言模型，模型就知道哪些调用是允许的

# 怎么保证模型不吐出坏掉的JSON
语言模型并不保证生成格式正确的工具调用，最典型的翻车就是JSON 少了个右括号、解析器直接抛异常、数据拿不出来；解决方法就是约束解码、用JSON Schema表达；不过约束只保证形式，不保证真实性、权限、工具选择是否恰当、或任务是否成功，一个能被解析成Python的字符串，跑起来照样可能是错的

如何实现约束：上下文无关文法表达JSON Schema (因为JSON可以任意深地嵌套)，正则文法的有限状态自动机解析不了上下文无关文法，于是引入下推自动机pushdown automaton，给自动机加一个栈；状态负责追踪当前在哪条规则上，栈负责记住嵌套的规则该返回到哪里，一个记局部位置，一个记任意深的嵌套；具体来说，每当LLM预测下一个token的logits，就拿文法查一遍，合法的token记1，非法的记0，把所有非法token的logit设成负无穷，再重新归一化，于是概率只落在合法token上，这样就保证生成合法输出

# 工具如何暴露给LLM？

* 传统做法：全量注入，每次请求都会将所有工具定义序列化成文本，全量塞入每次请求。缺点：
  * token爆炸 (每轮对话固定多出几千token的开销)，成本增加
  * 占用大量上下文，导致上下文窗口不够，模型聪明程度降低
  * 工具选择准确率下降 (模型要在更长的清单里做匹配，注意力被稀释，选错、不选或“瞎选”的概率都会上升)
* 业界做法：
    * [工具检索Tool Search](#semanticSearch)：先用一个轻量级的检索步骤/检索工具 (结合关键词BM25&语义Embeddings或regex)，从全量工具库中筛选出最相关的Top-N候选工具，然后再把这Top-N个工具的定义交给模型做最终选择$\rightarrow$工具披露可以不是一次性配置：记录搜索命中率、最终调用率、误选率和工具描述占用的token之后，可以发现哪些工具应该默认出现并提供完整声明 (高频、低风险、输入稳定的工具)、哪些工具更适合按需加载 (低频、高风险、描述很长的工具)
    * 好处：节省上下文的消耗
    * 可改进空间：

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/improve.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    tool_search语义搜索的改进方向
</div>

## 使用tool_search来进行semantic search语义搜索 {#semanticSearch}
参考[Claude Cookbook：Tool search with embeddings](https://platform.claude.com/cookbook/tool-use-tool-search-with-embeddings)以及我的[Claude Code工具调用源码深入解析的怎么暴露工具-工具搜索延迟加载-semantic search部分](https://clementineyyy.github.io/blog/2026/claudecodeTools/)

# LLM如何判断是否调用工具、调用哪个工具？
见我的[Claude Code工具调用源码深入解析的如何判断是否调用工具、调用哪个工具部分](https://clementineyyy.github.io/blog/2026/claudecodeTools/)

# 如何判断工具能否真正执行？
见[Codex工具调用源码深入解析](https://clementineyyy.github.io/blog/2026/codexTools/)、[Claude Code工具调用源码深入解析](https://clementineyyy.github.io/blog/2026/claudecodeTools/)和[Pi Agent工具调用源码深入解析](https://clementineyyy.github.io/blog/2026/piTools/)的对应部分

# 一些常用工具
## Bash工具
用来执行Shell命令，可以运行任何CLI工具 (包括git、npm、docker、curl等)、执行脚本

## 代码检索工具
代码检索是把和当前任务相关的几个片段塞给模型
harness[不用RAG来检索代码的原因见我的RAG笔记](https://clementineyyy.github.io/blog/2026/RAG/#rag%E7%9A%84%E4%BC%98%E7%BC%BA%E7%82%B9)，而是用代码检索工具；<mark>整个过程是模型一步步推进的，每一步看到上一步的结果，决定下一步搜什么、读什么，每一步都基于上一步的结果调整方向</mark>，而RAG是一次性召回、没有循环

### glob
按文件名模式pattern (如\*\*/*.tsx)找文件，设计：
* 结果按修改时间倒序排列：最近改过的文件排在前面，因为大部分时候，最近改过的就是跟当前任务最相关的，这是个很朴素但很有效的启发式规则
* 结果有100文件硬上限：超出会截断，避免输出爆炸把上下文塞满，模型如果还想看更多，可以收紧pattern再搜一次

### grep
按内容关键字找代码；单独使用grep工具而不使用bash工具调命令grep -r "xxx" .的原因：
* 权限统一管控：bash是个万能工具，理论上能跑任何命令，包括rm、curl、git push，用grep工具相当于在高频操作上单独画了一道权限闸门，更安全
* 输出格式可控：直接跑bash grep，输出就是一坨纯文本，但grep工具可以提供结构化输出：行号、上下文行、按文件分组、甚至支持显式匹配行的内容、只返回匹配文件名和只返回匹配行的数量三种粒度，让模型按需选择，token浪费少很多$\rightarrow$<mark>所以只返回检索到的相关代码片段/文件路径 (默认)/计数</mark>，~~而不会把整个目标文件放进上下文~~
* 性能：claude code的grep底层用的是ripgrep，不是传统 grep；ripgrep是Rust写的，多线程并行、自动尊重.gitignore (不去搜垃圾目录如node_modules)，速度比传统grep快很多

### read
按需读文件内容，需要哪部分就只读哪部分：
* 默认只读2000行，超出会截断；如果文件超出2000行，那么模型可以指定offset和limit参数，分段读取 (比如先读1到2000行看看大概结构，确定要看的具体位置，再offset=3500, limit=500精准读那一段)
* 每次都直接stat磁盘文件、读取最新内容，不缓存、不索引、不预处理：只要刚改了文件，下一次read立刻能看到新内容，实时不滞后


# Skills
<mark>把反复使用的经验整理成可复用、可发现、可按需加载的能力包</mark>，适合沉淀那些“不是一次性问题，而是经常重复出现的一类任务”，比如代码审查规范、Git提交信息格式、数据分析步骤、周报/研报/PRD模板、API调试流程、前端UI审查清单、SQL生成校验规则和企业内部文档写作规范；tool是让agent能做一个动作，skill是告诉agent做这类任务时应该按什么方法、标准和流程来做

为什么需要skill：
* 避免prompt过长，每次调用都浪费上下文
* 避免到处复制同一套规则&工作流，让多agent之间保持一致
* 避免规则、模板、脚本、示例散落在聊天记录、代码注释和文档里，保持一致性和可维护性
* 团队成员可复用skill已经打磨好的工作流

SKILL.md通常分成两部分：
* YAML Frontmatter：给模型或框架看的元数据，含有各种字段
* Markdown正文：给agent执行任务时看的详细说明、详细写清怎么用

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/skills.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    一个技能包的标准结构
</div>


## 渐进式披露
将技能信息分为三个层次，智能体按需逐步加载，既确保必要时不遗漏细节，又避免一次性将过多内容塞入上下文窗口，避免模型面对太多技能时更难选择；技能太多会拖累性能，因为即使元数据很短，加入无关技能也会拉长上下文、分散模型注意力，所以要控制技能数量

step1. 元数据Metadata：每个技能都存放在一个独立的文件夹中，核心是一个名为SKILL.md的Markdown文件，这个文件必须以YAML格式的Frontmatter开头，定义技能的基本信息；当<mark>智能体启动时，它会扫描所有已安装的技能文件夹，仅读取每个SKILL.md的frontmatter部分，将name和description加载到系统提示词中；而MCP实现中，当客户端连接到一个服务器时，通常会通过tools/list请求获取所有可用工具的完整工具定义JSON Schema (一次性加载全部)</mark>

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/test.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    测试skill触发是否稳定，skill完全取决于模型根据上下文判断该不该触发
</div>

step2. 指令instructions：当智能体通过分析用户请求，判断某个技能与当前任务高度相关时，会读取该技能的完整SKILL.md文件内容，将详细的指令、注意事项、示例等加载到上下文中

step3. 脚本与参考Scripts&References：对于更复杂的技能，SKILL.md可以引用同一文件夹下的其他文件：脚本、配置文件、参考文档等，智能体仅在需要时才加载这些资源 (只把脚本输出~~而非代码本身~~读进上下文)；这样设计的好处：
* 无限的知识容量：通过脚本和外部文件，技能可以"携带"远超上下文限制的知识。例如，一个数据分析技能可以附带一个1GB的数据文件和一个查询脚本，智能体通过执行脚本来访问数据，而无需将整个数据集加载到上下文中
* 确定性执行：复杂的计算、数据转换、格式解析等任务交给代码执行，避免了LLM生成过程中的不确定性和幻觉问题

## Skills撰写技巧
* 渐进式披露/按需读取：SKILL.md只写高频主干流程，把低频的、超长的细节拆到references目录，正文里留一句指路的话就行
* 如果skill里有一步是固定的机械操作，比如某种固定格式的转换，与其在正文里教模型“第一步第二步第三步”，不如直接写个脚本放进scripts目录，正文里一句“执行这个脚本”

## Skills VS MCP
两者是互补而非竞争关系：
* skill给的是领域专业知识和流程，提供了操作手册或SOP (标准作业程序)，教导智能体在特定场景下如何正确组合使用这些工具、告诉LLM该怎么做
* MCP给的是工具：提供标准化的访问接口，让智能体能够够得着外部世界的数据和工具
* 两者的加载方式也不同：读取每个SKILL.md的frontmatter部分，将这些元数据加载到系统提示词中 (按需加载)；而MCP实现中，当客户端连接到一个服务器时，通常会通过tools/list请求获取所有可用工具的完整工具定义JSON Schema (一次性加载全部)
* Skills和MCP组合架构的优势在于：
  * 关注点分离：MCP专注于能力，Skills专注于智慧
  * 成本优化：Skills渐进式加载大幅降低token消耗
  * 可维护性：业务逻辑Skills与基础设施MCP解耦
  * 复用性：同一个MCP服务器可以被多个Skills使用

# MCP扩展
MCP不仅可以暴露工具，MCP可以暴露的范围包括：
* Tools执行动作：由模型触发，让模型自动决定何时调用；当客户端连接到一个服务器时，<mark>通常会通过tools/list请求获取所有可用工具的完整工具定义JSON Schema (一次性加载全部)</mark>
* Resources读取内容：应用/宿主决定如何使用、如何纳入上下文
* Prompts可复用的提示词模板/工作流模板：由用户显式选择，触发某种模板化工作流

## MCP的作用
1. MCP (Model Context Protocol)提供了一套跨应用、跨框架、跨宿主都能复用的统一连接标准/通信规则，<mark>让不同agent/AI应用可以用相同、统一的方式发现和调用不同的外部工具和数据源 (重点是标准化接入和跨应用复用)</mark>，~~而不需要每接入一个外部系统，都要单独定义工具说明、参数格式和返回结果，也不用每个AI应用都重复接一遍外部系统 (例如同样是接GitHub、Slack、数据库、文件系统，cursor要写一套，claude code要写一套，自研agent平台又要写一套)~~；MCP (理解为充电转换器)给AI (理解为手机)和外部工具 (理解为各国不同型号电源)之间定一个统一的插口，工具方照着协议实现一个MCP Server，任何支持MCP的AI应用都能直接插上用，不用再各家单独适配；外部服务通过MCP告诉agent自己能提供什么数据和操作，agent再根据当前任务选择对应的能力
2. 真正的价值：<mark>多一层安全/凭证代理，把凭证分开，让MCP server 去中介访问</mark>，~~而不是把上游secret直接转发给模型~~ (如果你把GitHub token直接给Agent，结果Agent哪根筋不对、把它push到了你的公开仓库，就会导致账号沦陷、仓库全被装上恶意软件。所以你要给Agent的，是一个即使泄露也相对无害的东西MCP key，真正的凭证由MCP server保管、在上游那侧使用)：
   * MCP API key：给运行Agent的进程，用来认证进入MCP server
   * Upstream API key (比如你的GitHub token)：只给MCP server，绝不给Agent

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/mcp.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    mcp 的安全隔离价值
</div>

## MCP架构
客户端-服务器架构：
* MCP Host：MCP主机，是用户真正交互的应用 (例如IDE、桌面客户端、聊天应用、自研AI平台)；一个Host可以连多台Server
* MCP Client：MCP客户端，是Host内部负责和某个MCP Server建立协议连接的组件；一个具体Client通常对应一条到某台Server的直接连接
* MCP Server：MCP服务器，对外暴露Tools/Resources/Prompts等能力的服务

MCP工作流程：
1. Host/Client发起连接，Client和Server做初始化，双方声明各自支持的capabilities，客户端Client发现服务器Server提供的tools/resources/prompts
2. 用户提问与上下文注入，模型/应用决策，按需调用或读取：Host把用户问题+已发现的工具说明/资源信息/提示词信息一并提供给模型或应用逻辑，模型决定是否需要调用某个Tool，或者应用决定是否读取某个Resource、选用某个Prompt
3. 路由与执行：Host/Client按协议把请求发给MCP Server，Server在自己的进程或远端服务中执行真正的逻辑，例如查天气、读文件、查数据库
4. 结果回传与继续生成：Server把结果返回给Client，Client再把结果交回Host，由Host继续让模型生成最终回答，或者直接展示给用户


# 业界工具调用实践对比

相同点：
* 工具定义可见范围：LLM都会看到<mark>工具定义 (仅包括名称、描述、参数</mark>，由服务器端发给LLM)，这样才能写出包含name和parameters的tool_use block
* 工具并行执行：客户端允许并行执行之后，模型自己决定要不要并行 (这只是决定模型能否在一次回复里输出多个tool_use，只是允许模型并发提出多个工具调用，并不代表客户端一定会同时执行它们)；模型输出多个tool_use后，客户端在真正执行前，还会查每个工具的是否允许并行字段/方法 (堵死了任意调用的后患)
* 单条工具调用结果返回时截断：超出阈值时截断
* LLM只能<mark>在上下文中看到工具调用结果</mark>，~~工具调用结果不是直接单独返回给LLM的~~
* 都会对未成功执行/错误的工具调用结果进行处理：不会抛出异常中断整个agent，而是把错误封装成一条消息，让LLM在下一轮请求中看到这条错误消息，并据此决定是否重试、修改参数或放弃
* 对于长工具调用都有处理：短工具调用可以一次等待结束，但是长工具调用需要在运行中观察新输出、与交互式进程继续通信，~~因此不能等到进程退出再返回~~

|  | Codex | Claude Code | Pi |
|:---:|:---:|:---:|:---:|
| 怎么暴露工具？ | 请求体tools字段存储模型直接可见的工具；若需要调用其他工具，则采用tool_search工具来搜索发现并保留工具定义在<u>input数组</u>中 | 请求体tools字段存储经规则过滤后模型可直接调用的工具；若需要调用其他工具，则采用延迟加载ToolSearchTool工具来搜索发现并将工具定义加入<u>请求体tools字段</u> | 根据一系列规则筛选工具，将其与system message累计的历史增量做差分增量声明，与历史system message总结出完整工具列表供LLM调用；LLM可工具搜索发现system message之外的工具并将其加入toolsAdded和<u>system message</u>中 |
| 延迟加载工具的可见性&持久性 | 延迟加载的工具被发现后~~不加入可见工具列表~~，<u>每次都需要重新调用tool_search才能再次发现</u> | 延迟加载的工具被发现后，工具定义进入tools字段、无需再次工具搜索 | 延迟加载的工具被发现后，工具定义进入可见工具列表、无需再次工具搜索 |
| 工具可见列表的更新 | 模型发送给API的tools字段<u>保持不变</u> | 每个step都会重新计算发给LLM的工具列表 | 可以在turn内部/step更新，如tool_search激活新工具 |
| 决定是否调用工具、调用什么工具 | tool_choice参数+提示词+LLM自行判定 | tool_choice参数+提示词+LLM自行判定 | 提示词+LLM自行判定 |
| 工具可见但拒绝执行的拦截机制 | Guardian策略审批和用户交互式审批 | hasPermissionsToUseTool：运行时权限检查 | 默认不实现beforeToolCall钩子接口，需要开发者自行实现；因此默认工具一旦可见，模型就能看到并生成调用 |
| 工具并行执行调度 | 实际由读写锁来控制 | 工具分成并行分组和串行分组，由Python中的asyncio.gather或JavaScript中的Promise.all来控制并行 | 任务调度器scheduler+allSettled连接策略等待全部完成才汇总返回+每个tool_call一个独立任务、独立运行 |
| 工具并行写避免冲突方式 | 无，后写入的会覆盖先写入的或者第二个patch因上下文行不匹配而失败 | <u>比较文件修改时间戳和内容</u>，如果文件自上次读取后被其他进程或工具修改，会拒绝写入并抛出错误 | <u>队列，同一文件的写操作必须排队等待前一个完成后才执行</u> |
| 工具调用结果返回截断方式 | 单个工具结果限制 (<u>两头都保留、中间截断；无完整路径暂存</u>)+单条消息聚合预算 (<u>只针对元数据</u>) | 单个工具结果限制 (<u>仅从前往后截断；有完整路径暂存可回看</u>)+单条消息聚合预算 (<u>针对完整工具调用结果</u>) | 仅单个工具结果限制 (<u>根据不同工具调用，选择从前往后/从后往前截断；有完整路径暂存可回看</u>) |
| 工具调用结果返回截断持久化存储 | rollout保存的工具调用结果也经过截断，但比返回给LLM的截断规则更宽松，<u>Rollout trace目录中的单独runtime_payload文件保留了完整的原始内容</u> | transcript保留的工具调用结果和发给LLM的请求体记录的工具调用结果一致 | 持久化到jsonl中的是截断后的结果，与发给LLM的请求一致 | 
| 工具调用结果返回形式 | 每个工具调用完成后，产生一个独立的ResponseItem::FunctionCallOutput追加到input数组后面返回给LLM (不会嵌套在一个返回消息中)；工具调用结果的顺序和工具调用请求的顺序保持一致 (FuturesOrdered保证) | <u>多个tool_result block存放在同一个message中</u>，添加到上下文后面返回给LLM；<u>工具调用结果的顺序和工具调用请求的顺序不必保持一致</u> | 工具调用结果按照toolCallId调用的顺序，独立追加在上下文后面 (不会嵌套在一个返回消息中)，即<u>工具调用结果的顺序和工具调用请求的顺序保持一致</u> |
| 工具调用结果返回类型 | 包装成ResponseInputItem::FunctionCallOutput返回给模型 | 包装成user message返回给模型 | 包装成ToolResultMessage返回给模型 |
| 长工具调用交互 | LLM/用户可以通过process_id向已经在运行的进程继续发送输入 | 不允许边运行边交互输入 | 不支持持续stdin交互 |
| 长工具调用跟进 | 流式输出、事件广播 | 轮询 | 流式输出、事件监听 |
| skill载入位置 | Skill catalog渐进式披露的结果追加到上下文最后 | skill产生的输出作为tool_result回到主对话，和普通工具结果一样包装成一条用户消息user message |  |
| skills过长处理策略 | 单条skill结果截断+整份skill清单<u>元数据</u>截断+优先级排序保留skill | 单条skill结果截断+整份skill清单结果截断+分级降级方案 | 无 |
| MCP工具暴露策略 | 延迟加载机制 | 延迟加载机制 | 暴露所有MCP工具 (需自行额外设置过滤钩子) |


具体见[Codex工具调用源码深入解析](https://clementineyyy.github.io/blog/2026/codexTools/)、[Claude Code工具调用源码深入解析](https://clementineyyy.github.io/blog/2026/claudecodeTools/)和[Pi Agent工具调用源码深入解析](https://clementineyyy.github.io/blog/2026/piTools/)

# 进阶：程序化工具调用PTC
本段落参考[Henry Li的文章](https://my.feishu.cn/wiki/CYANw7pSNiEhVckqaNXcCS8inAh)，并加以个人理解、分析、整理汇总


## 什么是PTC？
<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/vs.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    ReActLoop VS CodeActLoop
</div>

ReActLoop流程：
* 模型读取用户请求，选择一个tool，等待结果，把结果放进下一轮context，再选择下一个tool
* 适用场景：
  * 每一步都需要模型重新根据前一步判断/思考的任务，因为每个结果都会改变下一步的语义判断
  * 每次把调用展示给用户

PTC流程：用程序编排工具调用
* 模型自己生成一段程序 (~~不是程序员自己设定好的程序~~)，程序在受控运行时可以并行调用多个Tool；当调用工具时，暂停code execution、API返回一个tool_use block；工具执行、返回工具调用结果、code execution继续。程序把中间结果留在自己的执行环境中，在本地完成过滤、聚合和排序，压缩后只返回一份经过筛选的结构化结果
* 适用场景：步骤很多、多工具调用、控制流却很稳定且清晰的任务 (在这种情况下如果依然使用ReActLoop，模型每次都要重新判断下一步要调用哪个工具，会把大量中间结果送进context window，并且错误地把本来由程序完成的判断交给了模型)
  * 数据计算与数据分析：比如计算一组指标 (模型可以直接在文本里计算，但设计大量大数据时，代码更适合做精细运算、分组、排序和校验，避免大数据很快达到模型上下文窗口)
  * 并行查询多个信息源，再合并同一组字段：比如读取多个文件后生成一份表格 (需要查询多个来源时，程序可以同时发起请求；某个来源失败，程序可以记录错误并继续处理其他来源)
  * 对列表做去重、排序、过滤和分页 (ReActLoop可能让模型反复读取文件、解释每一段结果、再请求下一步处理，但PTC可以先调用读取工具，把数据交给程序完成字段统一、分组和异常筛选，只把异常行和必要的统计值交给模型)
  * 按固定先后顺序调用多个tool，并对暂时性错误做有限重试
  * 将稳定的HTML、Markdown或JSON模板填入新数据
* 好处：
  * (核心收益&#x2b50;) 中间结果留在程序里：大量原始搜索结果、表格行和重复字段不必全部进入模型上下文context，减少了中间往返、中间数据处理、上下文搬运带来的token消耗和多工具调用的端到端延迟 (工具调用次数本身并不一定减少)
  * 并发关系变得明确：避免顺序执行带来的额外不必要等待
  * 数据变换更稳定准确：数据处理步骤可以写成代码
  * 错误处理有了固定位置：代码可以区分超市、空结果、部分失败和权限错误等，再决定重试、降级还是交给模型判断
  * 执行过程可以回放：代码、工具参数、返回结果和版本都能记录，出现问题时可以重放同一条路径

## 怎么做PTC？特别适用Personal Agent
针对每天都会发生、每次又有一点变化的工作$\rightarrow$下一次遇到相似任务时，直接复用代码/作为新的轨迹样本继续改进

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/ptc.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    PTC价值和用法：代码固定规则+LLM灵活判断
</div>

## 步骤
可以参考[我的笔记中的pi-codemode部分](https://clementineyyy.github.io/blog/2026/piTools/#ptcpi-codemode)：

1. [类似我的Ai Coding文章中的观点](https://clementineyyy.github.io/blog/2026/aicodingMethodology/#%E4%BB%80%E4%B9%88%E9%97%AE%E9%A2%98%E6%83%85%E5%86%B5%E4%B8%8B%E4%BD%BF%E7%94%A8aillm)：将大任务分解为若干个小任务，把可预测、有固定处理逻辑的部分交给代码完成
2. PTC执行留下的轨迹/日志记录，作为RSI (Recursive Self-Improvement递归自我改进)的输入：先收集证据，再生成候选改动 (比如合并经常一起出现、输入输出边界相同且稳定的代码为一个工具)，使用历史输入回放，最后用evals和小范围发布确认改动提升了质量

# Computer Use Agents
Computer Use Agents可以是网页浏览智能体、操作桌面电脑的智能体、或者操作手机的智能体，它们和人类用的是同一个界面，即大多数应用都有的图形用户界面GUI，所以它们在和人类完全相同的空间里操作，输入是截图，动作是人类同款的点击、滚动、滑动、点按；Computer Use Agents的工作方式：
1. Observe：给它一个用户任务，再给它一份环境观察、通常就是当前电脑或手机屏幕的截图 (也可以是其他文本表示，但前沿CUA大多用截图，也就是用户自己做这件事时看到的画面)
2. Reason：模型输出一段推理 (通常是思维链)和一个要执行的动作 (点击、滚动、输入等)
3. Act：基础设施执行这个动作，拿到新的观察，再送回模型；这个循环一直重复，直到模型认为完成了、或者预算用完

computer use不能抢用户的鼠标，所以可以在隔离的后台会话里跑


# 参考文献
1. [工具调用菜鸟教程](https://www.runoob.com/ai-agent/ai-agent-function-calling.html)
2. [工具调用github仓库教程](https://github.com/didilili/ai-agents-from-zero/blob/main/17-Tools%E5%B7%A5%E5%85%B7%E8%B0%83%E7%94%A8.md#17---tools-%E5%B7%A5%E5%85%B7%E8%B0%83%E7%94%A8)
3. [codex源码](https://github.com/openai/codex)
4. [一文读懂OpenAI Codex源码的原理、架构与未来](https://www.cnblogs.com/smartloli/p/20684447)
5. [小林coding解读Codex](https://xiaolinnote.com/codex/source/codex_harness.html)
6. [PTC参考Henry Li的文章](https://my.feishu.cn/wiki/CYANw7pSNiEhVckqaNXcCS8inAh)
7. [Claude Cookbook：Tool search with embeddings](https://platform.claude.com/cookbook/tool-use-tool-search-with-embeddings)
8. [Claude Platform Docs的Tools部分](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview)
9. [DataWhale的Hello-Agents笔记](https://github.com/datawhalechina/hello-agents/blob/main/Extra-Chapter/Extra05-AgentSkills%E8%A7%A3%E8%AF%BB.md#agent-skills-%E4%B8%8E-mcp%E6%99%BA%E8%83%BD%E4%BD%93%E8%83%BD%E5%8A%9B%E6%89%A9%E5%B1%95%E7%9A%84%E4%B8%A4%E7%A7%8D%E8%8C%83%E5%BC%8F)
10. [卡耐基梅隆大学Agent课程中文解读](https://mp.weixin.qq.com/s/CiL3FxeS0KpjlnSWyfRY5A)