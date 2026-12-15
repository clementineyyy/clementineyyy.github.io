---
layout: post
title: Claude Code工具调用&skills源码深入解析
date: 2026-11-13 15:29:00
description: 本文结合Claude Code源码，详细分析了Claude Code工具调用&skills的方案设计、选择理由和实现细节。
tags: agent-harness
categories: technology-stack
citation: true
giscus_comments: true
toc: 
  sidebar: left
# thumbnail: assets/img/9.jpg   # 用于显示在文章列表中的缩略图
---

本文整理了本文结合Claude Code源码，详细分析了Claude Code工具调用&skills的方案设计、选择理由和实现细节。其中所有代码参考位置均对应笔者fork仓库，而非项目原始仓库。

---
# 三大类工具
## 跑在客户端上的工具
需要客户端来控制循环，每一次工具调用都是一次循环：模型请求调用工具、客户端执行工具、客户端返回工具调用结果、模型继续处理。

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/toolLoop.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    工具调用循环的最经典范式。当stop_reason是tool_use时，继续循环调用工具；当stop_reason是其他原因时，退出循环，由客户端处理成功 (如果stop_reason是end_turn)/报错逻辑
</div>

### 1. 用户定义的工具
对于特定应用的逻辑&专有数据，用户自己写工具定义、工具执行步骤并且返回结果。

工具定义：在API请求的顶层参数tools字段中指定

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/claudeTool.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    用户自定义的工具的定义，包括一些<a href="https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-reference#tool-definition-properties" target="_blank" rel="noopener noreferrer">可选属性</a>
</div>

[工具定义最佳实践](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools#best-practices-for-tool-definitions)


#### Anthropic tool runner (SDK)
使用[tool runner](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-runner)~~不再需要手写循环：调用API、检查stop_reason、执行工具调用、append追加工具调用结果、重复~~。tool runner将每个工具定义为一个函数，把消息传给client.beta.messages.tool_runner() (client就是LLM API)，在循环结束后把最终消息返回给客户端。错误处理、结果格式化、上下文消息管理都由tool runner来处理

#### Web搜索工具
* 来源：直接作为内置工具导入和注册，~~而不是通过MCP导入的~~
* 在工具搜索延迟加载中被标记为shouldDefer：首个turn不完整发出，需通过ToolSearchTool发现后才完整出现
* 具体搜索执行由Anthropic原生Web Search API实现：源码不实现搜索引擎的爬取、索引、排名等底层逻辑


### 2. Anthropic模式工具
对于常见操作&标准的桌面操作，比如管理剪贴板信息、执行shell命令、编辑文件、控制机器或浏览器等，Anthropic提供了工具定义，但仍由客户端来执行工具

相比于使用用户自定义的同等功能的工具，使用Anthropic模式工具的好处在于：这些工具定义已经被内化到Claude模型中了。Claude模型在这些工具上被优化训练了很多次，所以可以更可靠地调用这些工具、并从错误中恢复

[client toolsets](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-reference#client-toolsets)包括computer use tool和browser use tool：tools中的一个入口声明了固定的一系列工具，这些工具的名称、描述和参数由Anthropic定义，由客户端执行工具调用
* 该入口没有name，因为日期标志的type字段固定了成员名称；其他参数如configs、cache_control和allowed_callers (只接受direct)都是可选的
* configs字段调整每个工具成员：
  * 键key是工具成员的名称，值value只接受enable和defer_loading两个字段
  * 省略的成员保持默认值
  * 未知的成员名称或成员值中的任何其他字段都会被拒绝，禁用所有成员的configs也会被拒绝 (需要改为省略该条目)
  * 被禁用的成员会从Claude接收的工具中移除。如果Claude仍然指名调用它，需要返回一个名为tool_result的错误
* 需要为每一个成员工具设置defer_loading并给每个启用的成员工具相同的值，而不是在入口设置：在工具搜索时，工具集作为一个定义进行加载和展开；当所有启用的成员都延迟加载时，只有本身未被延迟的工具搜索tool_search工具才能呈现该工具集，因此需要在同一请求中声明一个tool_search工具
* 如何处理成员工具的调用：tool_use block中的name字段是成员工具的名称，toolset_name字段是computer或者browser，input字段是成员工具的参数

## 3. 跑在服务器上的工具
对于web_search，web_fetch，code_execution和tool_search，由Anthropic服务器来执行工具调用循环，客户端直接得到结果。客户端一个请求可能导致好几个服务器工具调用，但是服务器工具调用循环是有迭代次数限制的。当模型达到迭代次数限制但是还没有结束循环时，服务器会返回stop_reason: "pause_turn" (意味着工作未完成)而不是"end_turn"，让模型继续处理


# 怎么暴露工具？
取出当前环境下理论上可能出现的全部工具全集，经规则过滤之后将工具子集放入本turn发给LLM的请求体的tools字段中。请求体的tools字段装的是每一个已入选工具的完整schema (name+description+完整的input_schema本质上是该工具的调用参数parameters，src/Tool.ts中Tool接口的绝大部分方法，是Claude Code客户端本地框架内部使用的运行时协议，不会发送给LLM，LLM也完全看不到)

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/available.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    发送给LLM的tools参数中只有name+description+parameters，其他方法只和工具自己本身执行相关，不在LLM调用请求考虑范围内
</div>

## 机制：工具搜索<mark>延迟加载</mark>ToolSearchTool
文件：src/services/api/claude.ts，line 1154-1174
参考文献：[Claude code的tool search tool](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool)， <mark>每个step都会重新计算发给LLM的工具列表</mark> (下一个step发送请求时，未发现的deferred工具会被加入filteredTools，随完整schema含defer_loading: true，发给LLM)

1\. 每次turn的请求体里：
Initially, Claude’s context contains only the tool search tool and any non-deferred tools.

✅ 非deferred工具：都在，带完整schema

✅ ToolSearchTool：在，带完整schema，所以可以发现更多工具

✅ 发现的deferred工具 (defer_loading: true)：都在，带完整schema，所以是延迟加载、在turn内的step之间动态追加的

❌ 未发现的deferred工具 (defer_loading: true)：不在请求体里，模型完全不可见

2\. 模型调用ToolSearchTool想要的工具，服务端返回包含tool_reference块的结果，这些会被记录进消息历史，在下一次submitMessage时 (依然在同一个turn内，因为是while循环loop，终止了才返回给用户回答)同样经过step1的处理，搜索到的工具就出现在请求体里了，模型就能看到它的完整定义并调用

3\. 如果不使用ToolSearchTool，那么没有被权限或其他前置过滤逻辑排除的deferred工具直接出现在请求体中 (else部分的逻辑)$\rightarrow$所以启用ToolSearchTool的作用是延迟加载deferred工具，避免一次性把所有工具都塞进prompt消耗token

### 如何使用tool_search来进行semantic search语义搜索 {#semanticSearch}
工作原理：比较文本的含义，~~而不是只是搜索关键词~~，因此需要将每个工具的定义 (包括名称、描述、参数)变成一个embedding向量，从而捕捉到它的语义信息。如果两个文本有相似的含义，那么它们的embedding向量在向量空间中会很接近，用余弦相似度来衡量相似程度

step1. 把以结构化JSON格式表示的每个工具的定义 (包括名称、描述、参数)变成一个人类可读的文本表示形式

step2. 使用SentenceTransformer's all-MiniLM-L6-v2 model或其他模型，将这些文本转换为embedding向量

step3. 开始语义搜索。先把LLM以自然语言表示的搜索请求 (比如"I need to check the weather" or "calculate investment returns" )映射到相同的向量空间，再计算请求向量和每个工具向量之间的余弦相似度，排序之后选出最相关的Top-N个工具

step4. <mark>一旦一个deferred工具 (如MCP工具)通过ToolSearchTool被发现，它就会持续可见、发现后被记住、完整schema出现在下一轮请求的tools字段中，模型可以直接调用</mark>，~~后续使用不需要再次调用ToolSearchTool~~

## 与codex不同
codex在普通模式下，如果不使用tool_search，模型永远只能看到和调用Direct/DirectModelOnly级别的工具

# 如何判断是否调用工具、调用哪个工具？
一句话总结：<mark>由LLM自己决定是否调用工具以及调用哪个工具 (Claude Code会根据任务决定使用哪种工具，这是模型在训练的时候学习到的模式，不存在硬编码的路由)+参数tool_choice和系统提示词的限制</mark>

使用可选参数tool_choice：tool_choice中的type字段由程序员决定 (auto放权给LLM、any和tool强制必须使用工具、none强制不使用工具)，不是由LLM决定的。如果不传，默认就是{"type": "auto"}，意味着由模型自己决定：是否要调用工具 (如果请求和某个工具描述的能力相匹配、并且答案不在上下文中)还是直接回复、调用哪个工具、工具参数填什么

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/whentool.png" class="img-fluid rounded z-depth-1" %}
    </div>
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/toolchoice.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    Claude Code的tool_choice参数可以调整LLM调用工具的时机。不过并不是所有模型都支持tool_choice参数中的any和tool选项
</div>

当tool_choice是any或者tool时，需要注意：
* 模型在使用工具前不会输出自然语言回复或解释，尽管模型被显式要求解释。这不会导致模型表现下降，但如果你希望模型在提供自然语言解释的同时使用特定工具，可以设置tool_choice为默认的{"type": "auto"}，并在用户提示词中加入明确指令。比如"What's the weather like in London? Use the get_weather tool in your response."
* 强制工具调用也会导致模型跳过思考。模型输出以tool_use block开始，并且没有thinking block。如果想让模型在调用工具之前思考，也是设置tool_choice为默认的{"type": "auto"}，并在用户提示词中加入明确指令。

也可以由系统提示词来控制模型的工具调用。比如在系统提示词中明确指出"Use the tools to investigate before responding."、"Always call a tool first before responding."

PS. 当在Claude API中调用工具的时候，API会根据工具定义、工具参数和用户特定的系统提示此来构建一个特殊的[系统提示词](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools#tool-use-system-prompt)，让模型使用指定工具并提供合适的上下文让工具正确调用

# 如何判断工具能否真正执行？
这是运行时gate，在agent实际调用某个工具之前进行检查；即使工具可见/出现在tool list里，仍可拒绝执行

hasPermissionsToUseTool：运行时权限检查，基于tool名称、输入内容、上下文等动态决定允许/拒绝/需要用户确认；如果结果不是allow也不是deny，即需要用户确认，则弹出permission prompt工具询问用户；用户拒绝后behavior为 deny，工具不执行

# 返回工具调用结果
因为<mark>工具调用结果放在上下文中才能被LLM看到</mark>，~~不是直接把工具调用结果返回给LLM~~，所以要限制每次工具结果的长度，避免一份特别长的工具调用结果就占掉大量上下文空间；两层长度限制：
* 单个工具结果限制：单个结果超过maxResultSizeChars (默认50K，由GrowthBook或工具声明中的maxResultSizeChars字段定义；但ReadTool工具该字段设为Infinity不限制，避免Read→文件→Read循环)时，持久化到磁盘，<mark>模型只看到2KB preview+文件路径</mark>
* 单条消息聚合预算：在<mark>每轮queryLoop开始时 (针对之前query中的旧工具调用结果</mark>)，若一条用户消息里所有tool_result总和超过200K时，持久化最大的几个块到磁盘，替换为preview+文件路径给模型看

<mark>会话持久化记录日志transcript和发给模型的请求体记录的工具调用结果都是经过applyToolResultBudget处理后的messagesForQuery</mark>；完整内容保存在会话目录下的 tool-results/子目录里

## 工具跑挂之后，对话凭什么还能继续？
问题：API规定<mark>每个tool_use块，必须有一个对应的tool_result块跟它配对，如果消息历史里有个孤零零的tool_use没人接，下一轮请求直接被API拒收，报错说“工具调用ID对不上”</mark> (比如模型刚吐完tool_use块，网络突然断了，工具根本没开始跑；或者工具跑到一半，用户按了Ctrl+C；或者模型出了问题，主循环临时切换到备用模型，即模型降级，前一个模型吐出的tool_use就没机会执行了，此时消息历史里就有了孤立的tool_use块。你不处理，下一轮想再调模型，API直接拒收，会返回一个请求格式不对的错误)

claude code的解决方案：tool_result以user消息形式返回给模型，合成一个假的工具结果塞回去，内容写“这个工具因为XX错误没执行”；yieldMissingToolResultBlocks函数标明类型是tool_result、内容是错误消息、is_error: true告诉模型此次调用失败、附上对应的工具调用ID让API能配对上，让模型知道上个工具失败了，从而做出合理的下一步决策；各种出错情况和对应的错误消息如下：
1. 工具不存在/模型调用了未暴露的工具名：\<tool_use_error\>Error: No such tool available: ${toolName}</tool_use_error>
2. 工具调用被系统/用户中止abort：取消提示CANCEL_MESSAGE："The user doesn't want to take this action right now. STOP what you are doing and wait for the user to tell you how to proceed."
3. 工具执行时抛出运行时异常、工具内部运行失败：捕获工具call()执行时抛出的任何异常，构造详细错误信息，包含工具名和原始错误消息
4. 输入验证失败、Zod schema不匹配：错误内容前缀为"InputValidationError:"
5. 工具自定义验证失败，tool.validateInput()返回false：错误内容直接使用工具返回的message
6. PreToolUse Hook或canUseTool拒绝权限：返回权限拒绝原因
7. 平行工具中一个错误导致其他工具被取消：当多个工具并行执行且其中一个失败时，其他尚未开始的工具会被取消并返回此错误

## 模型输出被截断了，怎么让用户根本感觉不到
模型每一次返回都有个最大token数限制：Claude Code常规默认是32k，但在某些灰度场景下会被压到8k以控费，一旦模型一口气想吐12k的内容，到8k就被强行截断，剩下的4k没出来，这种状态在API协议里叫“输出token上限错误”。~~一个简单的实现是直接弹个错误框“输出过长了，请重试”；或者更糟，干脆忽略截断，让你看到一段戛然而止的回答~~；claude code的处理办法如下：

step1. 静默升档：模型第一次触发8k截断时，主循环不报错，悄悄把上限调到64k然后重试这一轮，用户完全感知不到出过错，只是觉得这次模型答得稍微慢了点

step2. 在下一轮消息里轻轻推nudge一把，让模型自己续写：对于长输出，如果调到64k还截断，这时候主循环会在下一轮的消息里，塞一段话给模型：“上次输出超长被截断了，请直接从断点续写，不要道歉、不要回顾你刚才在干什么、把剩余工作拆成更小的块”；但nudge不能无限循环，会陷入死锁，所以源码里写死了3次上限：续写3次还不行，主循环就老老实实退出，返回原因“输出超长救不回来”


# 如何并行工具调用？
## 是否并行-由LLM决定
* 可以在系统提示词和用户提示词中让模型使用并行工具调用，以提升效率
* 也可以[设置tool_choice对象中的disable_parallel_tool_use字段](https://platform.claude.com/docs/en/agents-and-tools/tool-use/parallel-tool-use#disable-parallel-tool-use)
* 每个工具都有一个isConcurrencySafe(input)方法，默认返回false，表示是否允许并行字段。在运行时传入本次工具调用的input来动态判断，据此将同一次模型请求中的工具分批次地分别放入并发分组和串行分组：
  * <mark>相邻的并发安全工具合并成一批batch并发执行，一旦遇到非并发安全工具或中间断开，就新建一个batch</mark>；而且并发批次内的工具执行后对会话上下文的修改contextModifier不会立即生效，而是等整个并发批次全部结束后再按顺序应用，这样并发工具之间不会互相干扰上下文；并发可以减少等待时间 (比如同时读多个文件、同时grep/glob)
  * <mark>非并发安全工具每个独占一个batch串行执行 (每个工具必须等上一个完成，一个工具就是一个batch)</mark>；避免竞态条件和上下文污染 (比如一个工具改写了文件，另一个工具紧接着读同一个文件，必须按顺序)
  * 批次batch之间也是串行顺序处理的

如果在并行工具调用时，前置工具调用未完成，可以返回is_error字段为true，并用自然语言说明，Claude可以在下一轮中重新解决工具调用问题。为了减少有依赖关系的工具调用一起出现，可以在系统提示词中加入“Only batch tool calls that are independent of each other.”

## 具体实现并行 {#sync}
### 工具并行执行调度
由Python中的asyncio.gather或JavaScript中的Promise.all来控制

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/ccSync.png" class="img-fluid rounded z-depth-1" %}
    </div>
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/syncDiff.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    asyncio.gather和Promise.all的逻辑；以及它们和codex读写锁的区别
</div>

### 避免并行写冲突
分层防御策略：
1. 并发层默认将文件写入工具串行化、并发不安全
2. 执行层通过乐观并发控制、读取时间戳比对做二次保护：
   * 在canUseTool之前从readFileState缓存中获取上次读取该文件的记录 (FileStateCache记录每个文件被读取时的快照，使用默认25MB的LRUCache防止内存无限增长；路径标准化后存取，确保相对路径和绝对路径命中同一条目；写入成功后，readFileState被更新，所以基于旧内容读取的文件在另一个编辑工具写入后，其readFileState记录会失效)，如果文件修改时间晚于上次读取时间且内容确实不同，说明文件自读取后修改，拒绝编辑
   * 实际执行写入前的最后检查：加载当前状态并确认自上次读取后未被修改，比较修改时间和内容是否一致，如果不一致就拒绝写入并抛出错误、提示模型重新读取；读-检查-写是一个原子代码段，不会被其他协程插队

# 长工具调用的交互
短工具调用可以一次等待结束，但是长工具调用需要在运行中观察新输出、与交互式进程继续通信，~~因此不能等到进程退出再返回~~；处理流程如下：

step1. 前台长调用的进度跟进：轮询、定期读取输出文件尾部 (避免读取整个巨大文件)，增量输出，无限循环直到进程退出或被后台化；一旦resultPromise解决、子进程退出，立即返回最终ExecResult，循环结束

step2. 自动/手动后台化：前台运行超时后自动转为后台；用户Ctrl+B是手动后台化
* 前台调用会阻塞等待进程结束，然后把读取到的输出一次性发给模型
* 后台调用会立即返回backgroundTaskId，输出继续写文件，模型稍后再通过文件路径读取

step3. 后台任务完成通知、模型如何知道结果：XML封装任务通知task_notification，包含输出文件路径、状态completed/failed/killed和人类可读摘要，模型收到task_notification后，知道某个后台任务结束了：
* 如果状态是completed/failed，用Read工具读取输出文件路径指向的文件获取完整输出
* 如果状态是killed，知道任务被中止

step4. 交互式进程停滞检测：~~不支持向运行中的进程实时发送新stdin、不能边运行边交互输入~~，只能读取输出；每5秒检查一次输出文件大小，输出还在增长，说明命令还在跑；当检测到输出停滞已45秒且尾部像交互式提示符时，会发送task_notification建议模型杀死当前任务/用非交互方式重跑

step5. 大输出持久化、尺寸守护与超时处理：
* 大输出持久化：64MB是持久化上限，如果命令产生了 outputFilePath (输出写入了磁盘文件)，那么在超过64MB时截断，链接或复制到tool-results目录，供模型后续用Read工具读取
* 尺寸守护：每5秒检查一次输出文件大小，如果输出超过阈值 (默认150KB)且任务已后台化，那么因输出过大而杀死进程；只有在任务已后台化时才会因输出过大而杀死进程，~~前台任务不会被尺寸守护杀死~~
* 超时处理：如果启用了自动后台化且有超时回调，则将任务后台化而不杀死，否则发送SIGTERM终止进程



# Claude code的PTC
[Programmatic tool calling文档](https://platform.claude.com/docs/en/agents-and-tools/tool-use/programmatic-tool-calling)

在code execution容器中写代码，以程序化的方式调用工具

## 怎么实现PTC
step1. 在工具定义中加入allowed_callers:["code_execution_XXX"]，让工具在code execution中可以被调用

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/allowedCallers.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    allowed_callers字段具体定义
</div>

step2. Claude编写代码来调用工具

step3. 把完整的上下文历史信息和工具调用结果发给Claude
注意：携带工具调用结果的user message只能包含tool_result block；传递容器container的ID，否则会被API拒绝；发送和初始原始请求一模一样的tools array，这样才能继续运行暂停的代码

step4. 程序从暂停的地方开始继续执行、处理结果；后续也可以再次暂停程序来执行tool_use block，也可以完成code execution代码执行过程并让Claude继续这个turn (可以根据stop_reason字段来判断当前属于哪种情况)

step5. code execution代码执行过程结束，Claude提供最终回复


# Skills
每个skill是一个文件夹，里面放一个SKILL.md文件，文件开头有一段frontmatter (用两条横线包起来的元信息，里面有名字name和一句话描述description)；skill可以放在claude code内置目录、~/.claude/skills/用户目录 (用户级skill)、项目仓库.claude/skills/ (项目级skill)、插件、MCP远程服务器动态提供

## 渐进式披露
使用skillTool调用skill，SkillTool本身的schema中会列出可用skill名称，如果skill池发生变化 (比如新增/删除skill),SkillTool的description或输入schema可能会变化，这会导致tools数组字节变化，从而bust掉从system开始的prompt cache前缀；<mark>但SKILL.md内容作为SkillTool执行产生的newMessages，会被追加到上下文messages数组的末尾，这不会破坏已有的prompt cache前缀稳定性</mark>

step1. <mark>启动时只加载所有skill的名字和一句话描述，拼成清单、常驻上下文</mark>，~~正文一个字都不读~~，跟着系统提醒system-reminder一起送进上下文；Promise.all并行扫描所有技能目录，结果缓存：
* 上下文工程：
  * 单条skill结果限制：单条描述的硬上限是250个字符，超了直接截断
  * 整份skill清单结果限制：规定整份skill清单的预算只有上下文窗口的1%，超了直接截断；如果用户的skill实在太多、依然装不下，就使用降级方案：先尝试全量描述，超预算就按剩余空间把每条描述等比截短；再不行就走最极端的路线，第三方skill只留名字，描述全砍；但是官方内置skill的描述永远不被等比缩短/截断
* <mark>LLM怎么知道调用哪个skill：这里是skills在调用前唯一被LLM看到的地方，只是相信模型自己能看懂然后自觉调用</mark>，~~不需要任何检索~~；模型有时候会想起来但懒得用，看到匹配的skill，却自己顺手把活干了，所以在SkillTool的工具说明里规定只要有skill跟用户请求匹配上，调用它就是一票否决级的硬性要求，必须先调skill再说别的，绝不允许嘴上提到skill却不真正调用

step2. 模型判断当前任务需要使用skills时才完整读SKILL.md文件：skill产生的输出作为tool_result回到主对话，和普通工具结果一样包装成一条用户消息user message，直接插进了对话流 (但界面上不会像真的用户发言一样刷出来)；~~而不是作为system prompt插入，因为系统提示词在整个会话里是要反复使用的，考虑到缓存命中计费规则，改动它会导致提示词缓存Prompt Cache大面积失效，每轮都重新计费，而追加一条消息是纯增量，前面的缓存一点不伤~~

step3. 附录references&scripts按需读取


## 动态skill进阶小技巧
skill不只是静态文档，还可以：
* 接收参数：正文里可以写$ARGUMENTS占位符，用户敲/skill名 提示词 的时候，提示词会被原样填进占位符的位置；模型自主调用时同样可以传参
* 内嵌shell执行命令：正文里可以用!\`命令\`的语法嵌一段shell命令，skill被调用时，这些命令在技能被调用前先在宿主机执行，claude code会先把这条命令跑了，把输出结果填进正文，再把填好的成品交给模型；但是出于安全考虑，~~来自MCP服务器的远程skill，永远不执行正文里嵌的shell命令~~
* frontmatter字段中的paths字段是条件技能触发路径：声明了paths的技能是条件技能，当用户操作/改变/修改了匹配该路径/glob pattern的文件时，技能自动激活并注入上下文；这是一种精准触发的hook订阅模式

# MCP扩展
让AI模型能统一接入外部工具和数据源，如何管理MCP：
* 工具池集成：所有MCP工具在被统一进工具池时，名称通过buildMcpToolName()规范化，这个一致的命名格式让工具池中的MCP工具和内建工具保持统一schema，模型无需区分来源；MCP工具加载后，通过assembleToolPool()与内建工具合并到统一的工具池，对模型而言，无论工具来自内建还是MCP，都只是Tool接口的一个实例，Schema完全一致；而且~~不是将内置工具和MCP工具混合排序~~，而是<mark>内置工具排序后作为稳定前缀，MCP工具排序后追加，因为MCP工具变化时，内置工具前缀不变，就能利用缓存命中机制让缓存不失效、大幅降低API成本</mark>
* 描述长度限制MAX_MCP_DESCRIPTION_LENGTH：所有超过2048字符的工具描述会被强制截断，防止超长文档塞满模型上下文窗口
* 并发连接控制：防止启动时大量MCP并发导致卡死，本地默认3个并发 (可通过环境变量覆盖)、远端连接默认20个并发 (因为是网络IO，并发价值更高)

## MCP工具暴露
<mark>claude code的MCP依然使用延迟加载机制</mark>，~~而不是把所有工具预先加载到上下文中~~：MCP工具默认是deferred的 (除非设置alwaysLoad: true会永远不延迟，直接出现在初始prompt中)，启用工具搜索ToolSearchTool时只有已发现的MCP工具才会发送；只有当工具搜索未启用时，才会全部发送所有MCP工具 (因为没有deferred过滤)


# 安全机制
<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/buildTool.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    buildTool()的默认值策略
</div>


## 是否允许工具执行Tool Permission (应用层逻辑拦截)
文件：src/services/tools/toolExecution.ts的checkPermissionsAndCallTool函数中

step1. Zod schema校验tool.inputSchema.safeParse：硬约束参数类型，这一步只负责“类型是否对”，不负责“值是否合理”。如果失败不会退出系统，而是把错误栈封装成tool_result (is_error: true)返回给 LLM，让模型自行纠正后重试

step2. 每个工具可自行实现独立语义校验validateInput()：即使符合schema，还要确保语义正确。比如FileEditTool要检查新旧字符串是否相等、是否碰到了黑名单目录，FileReadTool要检查文件路径、页码合法性等。若返回result === false，同样返回错误tool_result给LLM重试，不继续执行

step3. Backfill隐式派生依赖：向输入结构深度注射诸如expandPath()类似的钩子依赖，供后续Hooks和canUseTool做安全审计审查。但不改变最终传给tool.call()的输入

step4. PreToolUse Hooks是工具执行之前的自定义拦截点：它既可以修改输入passthrough；也可以直接做权限决策：allow批准执行/deny拒绝工具执行/ask需要用户交互确认，弹出dialog展示给用户，用户手动选择是否允许 (Hook的结果仍受系统settings.json规则约束)；还可以直接叫停工具执行stop。如果拦截发生，程序将停止向该工具发起调用，转向构建并返回异常的UI卡片消息

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/toolHook.png" class="img-fluid rounded z-depth-1" %}
    </div>
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/hook2setting.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    Hook可产生的动作；系统settings.json规则 (denyList/askList+工具自身checkPermissions)是底线，Hook不能绕过这些强制规则，它们分层、共同保证了安全
</div>



## 工具执行环境Sandbox (系统级隔离)
更多见[Claude Code多智能体协作、安全机制 (钩子&沙箱与护栏)深入解析](https://clementineyyy.github.io/blog/2026/ccMulti/#%E6%B2%99%E7%AE%B1sandbox)

### 什么是沙箱Sandbox？
沙箱对于文件路径和网络域名分别构建白名单和黑名单，圈定了LLM可以直接访问操作的路径
* 白名单：直接写入本地
* 黑名单：在沙箱内表现为只读或不可见，沙箱内的写入要么失败，要么写入临时层 (不反映到宿主)；如~/.claude/settings.json (主配置不被篡改)、.claude/skills技能目录、当前工作目录的.claude/设置文件

默认不把所有工具调用强制放在沙箱里。沙箱是可选的、仅针对部分工具 (主要是Bash/PowerShell)，且默认处于关闭状态。文件写入工具 (FileEditTool等)完全不经过沙箱，直接操作真实本地文件

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/sandbox.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    什么是沙箱sandbox以及claude code的沙箱隔离策略
</div>

# 本地shell命令执行
直接在本地进程中，通过Node.js的child_process.spawn创建shell子进程，将stdout/stderr重定向到文件句柄或pipe，再读取文件内容返回给模型，~~而不是由子进程通过pipe直接把stdout/stderr交还给Node.js进程~~；如果输出太大就写入磁盘文件，返回文件路径给模型，模型可用Read工具读取

# 参考文献
1. [Claude Platform Docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview)
2. [Claude Cookbook：Tool search with embeddings](https://platform.claude.com/cookbook/tool-use-tool-search-with-embeddings)
3. [Github上的claude-code-analysis仓库](https://github.com/liuup/claude-code-analysis/blob/main/analysis/04b-tool-call-implementation.md)