---
layout: post
title: Codex多智能体协作、安全机制 (钩子&沙箱与护栏)深入解析
date: 2026-11-24 16:24:00
description: 本文结合Codex源码，详细分析了Codex系多智能体协作、安全机制 (钩子&沙箱与护栏)的方案设计、选择理由和实现细节。
tags: agent-harness
categories: technology-stack
citation: true
giscus_comments: true
toc: 
  sidebar: left
# thumbnail: assets/img/9.jpg   # 用于显示在文章列表中的缩略图
---

本文整理了本文结合Codex源码，详细分析了Codex多智能体协作、安全机制 (钩子&沙箱与护栏)的方案设计、选择理由和实现细节。其中所有代码参考位置均对应笔者fork仓库，而非项目原始仓库。

---

# 多智能体协作
主agent处理大任务时，搜索结果和中间资料很快就会挤占主上下文；<mark>subagent可以把小任务拆到独立上下文中并行完成</mark>，主agent负责分工、收集结果和整理结论，中间过程则留在各自的子任务里，多智能体协作的流程如下 (<mark>仅主从型</mark>)：

step1. 拆分：主agent找出可以独立处理的子任务，代码探索、资料整理、测试和问题归类这类互相独立的任务，很适合并行

step2. 派发：主agent为每个subagent指定目标、边界和输出格式<mark>每个subagent运行在独立的thread/session中，有自己的turn_context和ModelClientSession，但共享同一个物理工作区文件系统</mark>

step3. 执行：各个subagent在自己的上下文中使用模型和工具完成任务，codex对subagent的权限采取分层差异化处理：
* <mark>普通subagent默认继承主任务的exec policy权限模式，并在当前工作区内使用工具</mark>
* Guardian审查子agent：不继承父的exec policy规则，但它受到更严格的工具白名单 (只能调用exec_command、write_stdin、view_image、exec、wait五个工具)，且权限被强制缩为只读
* Review子agent审查任务：禁用web search搜索、协作工具、多智能体等功能，且审批策略设为“从不请求批准”，进一步收紧权限
* 多个subagent同时修改同一批文件时，则可能产生冲突 (可以在codex中分别创建多个顶层任务，并为它们选择独立worktree提供文件层面的隔离，subagent提供上下文和分工层面的拆分，两者层次不同)，具体见[如何避免并行子agent冲突部分](#如何避免并行子agent冲突)

step4. 回传：subagent把结论和必要证据返回主agent
* 父agent在wait_agent等待子agent结果时，如果子agent turn被中止，父agent会收到错误或中止事件，可以据此决定是重试、改用其他方案，还是向用户报告失败，决策权交给父agent或用户

step5. 合并：主agent等待各路结果，再去重并生成最终回答；subagent产生中间结果不需要全部堆进主上下文，<mark>主agent最后拿到的是整理过的结论、一条总结消息</mark>，~~而不是子任务的全部过程，subagent大量的工具调用和推理结果不会存在于主agent的上下文中~~

## 如何开启多智能体协作
默认仅在用户或AGENTS.md/skill明确要求时才spawn子代理、禁止主动spawn；Proactive模式下，代理主动判断并委派任务


## 子agent
subagent是codex临时派出去执行某个子任务的独立线程 (<mark>subagent和主agent运行在同一个进程内</mark>)$\neq$自定义agent是可以反复使用的岗位模板：普通的并行任务，不创建任何配置也能直接派subagent；只有某类分工经常出现时，才值得把职责写进.codex/agents/，以后重复使用



## 如何避免并行子agent冲突？
<mark>纯提示词：在系统提示 (spawn_agent工具描述)层面引导模型将任务拆分为互不重叠的写入范围</mark>，从源头避免并发修改同一文件；如果多个subagent确实同时修改同一文件，codex不会介入解决冲突，后写入的会覆盖先写入的，具体取决于底层文件系统/操作系统行为




# 安全机制
## 指令权限
分为Skip无需审批、直接执行，NeedsApproval需要审批 (可缓存，同一会话内已获批的相同操作，后续直接通过)，NeedsHumanApproval每次都需要人工决策，Forbidden禁止执行这4种

1\. 无需用户判断、直接执行Skip的指令：
  * Patch/文件编辑：只写入可写路径 (工作区根、允许的写入目录)，且要么权限配置是Disabled/External不加沙箱，要么平台有可用沙箱
  * Shell命令：当是默认权限approvalPolicy: "on-request"且权限配置不是read-only (即:workspace、:danger-full-access等允许写入的配置)，shell命令直接执行，无需用户判断，只有文件系统受限策略Restricted (比如:read-only权限配置或者配置了明确的读写根但非全盘写)才需审批；当--approval-mode never时，所有shell命令直接执行，失败直接返回给模型，不升级到用户

2\. 需要用户判断才能执行NeedsApproval/NeedsHumanApproval/Forbidden的指令：
  * 危险shell命令：比如rm -rf/sudo/危险PowerShell/危险cmd，如果沙箱升级请求Granular.sandbox_approval == false (危险命令需要沙箱提权)，那么禁止执行Forbidden；如果不是Granular.sandbox_approval == false，那么根据exec policy流程策略审批危险命令，如果有匹配的allow规则 (见C:\Users\用户名\\.codex\rules\default.rules)则Skip，否则通常也会进入NeedsApproval需要用户判断
  * 写入项目外Forbidden、只读沙箱且无可写根Forbidden、无沙箱可用且路径未知NeedsApproval
  * 标记为未信任untrusted的项目，所有指令都需要用户判断，除非显式信任

3\. MCP工具的权限：默认Auto，自动批准、不弹窗 (但Auto模式下若工具未声明只读read_only_hint = true或者声明破坏性destructive_hint = true，仍然需要用户审批、不会静默执行)；Prompt每次都提示用户、Writes仅写操作需提示、Approve需显式批准

## 沙箱Sandbox
默认权限模式会自动启用沙盒


### 沙箱的作用/什么是沙箱
沙盒限制智能体对计算机的访问范围、为智能体划定明确的工作范围，让它可以在这个范围内自主行动、完成常规任务，聊天中执行的命令默认在受限环境中运行，只能使用该环境授予的权限；沙箱规定了智能体可以自行执行哪些操作，例如可以修改哪些文件，以及命令能否访问网络；<mark>只要任务在这个范围内，智能体就可以继续执行、无需停下来等待确认，如果需要超出这个范围，就会进入审批流程 (沙盒和审批是两种相互配合的控制机制：沙盒设定技术边界、决定命令可以访问哪些文件和网络资源，审批策略决定智能体何时必须在越过边界/执行操作前暂停并请求审批</mark>)

为什么需要沙箱：
* 可以减少反复审批的负担：在已批准的范围内，智能体可以读取和编辑文件、运行常规项目命令，无需用户逐一确认低风险命令
* 更清楚地了解将任务交给智能体的信任基础：除了信任智能体的意图，还可以依靠系统强制执行的限制；这样既可以放心让智能体独立工作，也知道它何时会停下来请求帮助


### 沙箱的实现方式
step1. 平台无关的抽象层：负责权限策略解析、沙箱类型选择、命令行参数封装

step2. 平台原生强制执行层：使用各操作系统的原生机制来强制执行沙盒限制：macOS、Linux、WSL2和原生Windows上的实现方式各不相同

常见的沙盒模式包括：
* read-only：智能体可以查看文件，但必须获得批准才能编辑文件或运行命令
* workspace-write：智能体可以读取文件，在工作空间内编辑文件，并在该范围内运行常规本地命令；这是本地工作的默认模式，可以减少操作中断
* danger-full-access：智能体在没有沙盒限制的情况下运行；此模式会移除文件系统和网络访问限制，仅当用户希望智能体以完全访问权限执行操作时才应使用

# 参考文献
1. [小林coding的codex笔记](https://xiaolinnote.com/codex/basics/codex_engineering.html)
2. [chatgpt官方文档](https://learn.chatgpt.com/zh-Hans/docs/sandboxing?surface=app#how-you-control-it)