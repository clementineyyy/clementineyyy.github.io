---
layout: post
title: 多智能体协作、安全机制 (钩子护栏与沙箱)深入解析
date: 2026-11-24 16:55:00
description: 本文详细分析了agent多智能体协作、安全机制 (钩子护栏与沙箱)的方案设计、选择理由和实现细节。
tags: agent-harnessing
categories: technology-stack
citation: true
giscus_comments: true
toc: 
  sidebar: left
# thumbnail: assets/img/9.jpg   # 用于显示在文章列表中的缩略图
---

本文整理了agent多智能体协作、安全机制 (钩子护栏与沙箱)的方案设计、选择理由和实现细节。

---

# 多智能体协作
用处：
* 避免大量中间信息污染上下文窗口、导致上下文爆炸
* 明确agent职责：agent任务过多时容易跑偏
* 并发执行任务：提高任务执行效率

什么任务适合多智能体协作：
* 过程重、任务轻：比如大范围搜索、日志分析、专项审查
* 不能拆需要连续对话上下文的任务：比如反复讨论的方案

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/multiagent.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    使用多智能体协作的几种情况
</div>

多智能体协作常见方式：
* 父子型：主agent处理整个任务，遇到某个子问题时派一个subagent出去搞定，拿结果回来接着干
* 平级协作型：几个agent职责对等，通过共享状态或者消息互相协作
* 主从型：有一个专门的协调者agent，它自己不干活，只负责派worker、收结果、做合成，worker之间互不通信，全靠协调者调度

## 业界多智能体协作实践对比
相同点：
* 主agent只能看到subagent返回的总结消息，主agent的上下文中不包含subagent的详细工具调用和推理过程，这也是上下文管理的一部分

|  | Codex | Claude Code | Pi |
|:---:|:---:|:---:|:---:|
| 多智能体协作策略 | subagent和主agent运行在<u>同一个进程</u>内 | 父子型和主从型单会话单进程、swarm teammates跨会话跨进程 | <u>完全独立进程</u>，分为单任务、并行、链式模式 |

# 安全机制

## Hooks
由程序在固定时机自动执行动作 (如测试、格式化和安全扫描)，将动作绑定到任务的生命周期节点上，当任务运行到某个节点时，agent会自动调用预先配置的handler，不需要用户再次发送提示词；handler执行完成后，再通过退出码或JSON结果告诉agent是继续运行、停止当前动作，还是把新的上下文交回给模型

<div class="row mt-3">
    <div class="col-12 mt-3 mt-md-0">
        {% include figure.liquid loading="eager" path="assets/img/learningRoute/hooks.png" class="img-fluid rounded z-depth-1" %}
    </div>
</div>
<div class="caption">
    hooks的配置参数：PreToolUse能做拦截，检查这次操作合不合规，不合规直接不让执行；PostToolUse做善后，比如改完文件自动跑格式化
</div>

## 业界安全机制实践对比

|  | Codex | Claude Code | Pi |
|:---:|:---:|:---:|:---:|
| 沙箱启用条件 | 默认权限模式会自动启用沙盒 | 默认关闭 | 无 |
| 指令执行权限 | 危险shell命令有拦截规则 | 有allow的指令pattern、默认没有deny规则 | 默认全部执行，除非用户手动添加安全规则 |

