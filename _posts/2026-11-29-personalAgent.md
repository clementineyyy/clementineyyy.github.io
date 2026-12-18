---
layout: post
title: Personal Agent：面向个人的智能体
date: 2026-11-29 09:30:00
description: 本文是作者开发的Personal Agent项目文档。
tags: agent-harness ai-coding
categories: technology-stack
citation: true
giscus_comments: true
toc: 
  sidebar: left
published: false  # 暂时不公开
# thumbnail: assets/img/9.jpg   # 需要展示在文章列表中的缩略图
---



---
本地构建执行：http://127.0.0.1:4317/
npm run build
npm run start --workspace=pi-personal-agent

域名：personalagent.dpdns.org   来自https://dashboard.digitalplat.org/domains (2027/11/29到期，需提前续费)

目前本地代码和阿里云服务器上的网站不会自动同步。在本机改了代码，域名网站仍运行云服务器上的版本；需要把更新部署到 ECS 才会生效。

这次部署没有配置自动发布流程，所以更新需要手动触发。目前部署方式是把代码同步到服务器并重建、重启相关容器。之后可以配置 GitHub Actions：你把代码推送到指定分支后，由工作流自动部署到 ECS。即使配置了自动部署，本地尚未提交并推送的修改也不会自动上线。

# 技术栈

|  |  | 功能 |
| :---: | :---: | :---: |
| 数据库 | MySQL 8.4|  似乎不再用了？会话持久化用的是SQLite |


# 能讲的点
## 持续在线always-on
无论用手机还是电脑，通过聊天软件还是网页与Agent对话，你都在延续同一段交流，无需为不同话题或任务反复创建、切换会话。它保留当前讨论、近期消息和进行中任务的短期上下文，也持续整理你的偏好、项目背景和历史决定等长期记忆。切换话题、隔天回来或收到主动提醒时，都可以接着聊；后台任务的进度和结果也会回到这里

让agent运行在云端服务器上来解决这个问题，[github issue 3](https://github.com/clementineyyy/pi/issues/3)；可以操作本地PC，[github issue 18](https://github.com/clementineyyy/pi/issues/18)

踩过的坑：
1. 用户提示词“在我本地PC的"D:\桌面\AI交互疑惑.txt"中写入“hello world””，但是<mark>工具路由</mark>错了：模型把 PC 文件写入请求交给了云端的 write 工具；云端 write 工具受项目工作空间边界约束，不能写服务器项目目录之外的路径。这个边界本身正常；错误在于模型先把你的本地 PC 路径当成云端项目文件处理。它随后虽然也调用了 PowerShell，却没有完成指定文件写入，反而回到云端 write 并询问你换路径，见[codex 会话](https://chatgpt.com/s/cx_6b20a908b00c819185b044ce9f69e036)：解决办法是工具路由harness检查+提示词明确云端路径和本地PC路径不同、使用指令不同

## 任务执行时仍可对话
在资料研究、代码测试或文件处理期间继续提问、补充条件、调整优先级或取消任务，无须等上一项任务完成

目前使用agent teams/coordinator-worker架构，见[github issue 39](https://github.com/clementineyyy/pi/issues/39)；pi已有steering插队/follow-up排队追加消息设计，或者也可以使用dsh 主agent和subagent分开的设计，或者“和你持续保持沟通对话交流的 Agent 被我称为 Frontdesk Agent，简称为 Main Agent。临时被创建出来的、后台 Agent 被我称为 Executor Agent。Main Agent 可以通过文字或者实时语音与用户沟通，同时通过类似 spawn_subagent、 send_message 等工具创建、指挥 Executor Agent 工作”

## 主动帮助&服务
不仅要把事办完、还要持续关注和推动进展：围绕你关注的项目、日程和历史聊天记录，Agent 可以按约定跟踪软件更新、文档变化或待办进展，也可以在你允许的范围内主动发现相关变化。例如，你关注的开源项目发布新版本后，它会结合你的使用情况判断影响，再决定是否提醒。提醒的内容、时间和频率可以根据你的反馈调整，没有值得关注的变化时，也可以保持安静。

### Agent 唤醒来源
Agent 的唤醒来源包括：​
* 用户消息：新的委托、补充说明，以及对待确认事项的回复。​
* 主动服务（Proactive）：​
  * Heartbeat：每 30 或 60 分钟检查待办、近期聊天和 follow-up，按用户时区在夜间降低频次。​
  * 定时任务：到达明确约定的时间，例如每周五整理项目进展。​
  * 外部订阅：GitHub Repo 出现新 PR、商品价格变化、关注的公司发布财报，或股票波动超过设定阈值。​
* 内部续接：Executor Agent 完成任务、异步工具返回、后台任务结束，或等待的执行环境已经就绪。​

用户消息和主动服务可以启动任务，也可以恢复已有工作；内部续接事件则让已开始的工作继续执行。外部订阅可以由 Webhook 推送，也可以由程序轮询，并不需要每次检查都调用模型。​
​
你知道吗——Heartbeat 与定时任务有什么区别？​
定时任务通常带着明确指令，例如“周五下午生成周报”；Heartbeat 则定期检查“现在有没有值得推进的事情”。这里每 30 或 60 分钟、夜间降频是本文方案的调度选择，并非所有 Personal Agent 的固定配置。检查结果也可以是无需行动，不必每次都给你发消息。​
除了周期检查和定时执行，主动服务还应响应外部事件，例如 GitHub/GitLab 更新、商品价格变化或股票异动。​
​



有点像定时任务但是未测试：[github issue 2](https://github.com/clementineyyy/pi/issues/2)

## 任务持续推进
长期跟进事务：可以同时交办多项研究、整理和跟踪任务。关闭聊天或暂时离线后，云端任务仍会在授权范围内按约定执行；需要等待新材料或外部事件时，系统保存进度，条件满足后再继续。回来后，你可以查看结果、接着讨论，或安排后续工作。依赖本地电脑的操作，则需要等那台电脑在线时才能执行

解法：云端personal agent控制本地电脑PC
已安装本机和云服务器 Companion。见[github issue 2](https://github.com/clementineyyy/pi/issues/3)
* 桌面端只是连接器，真正的agent loop跑在云上，只有这样才可以随时随地交代工作，也可以连上多个设备，随时跟它联系。你不必先打开某一台电脑，才跟自己的agent说话。它会比一个做在本地的应用，扩展性更强；也正因为 agent 可以一直在线，它更容易接入到更多软件里：一个 always-on 的 agent，可以进到 Slack，进到飞书这样的 IM，也可以接管邮箱，接管 Notion。agent 脱离绑定的那一台电脑本身，才能成为真正的 always-on
* 同1个任务，来了1个新事件/变更（比如说git pull request/消息通知），需要及时做出反馈

## 记忆系统-长期记忆更懂你
记忆系统一定要做好了，不然personal agent不懂用户；项目资料、学习笔记、工作计划和历史决定关联起来，也记录从日常交流中逐步了解的偏好与工作习惯，便于你查阅、纠正和复用；它还可以把验证有效的步骤整理成可复用的 Skill、脚本或工作流程，减少重复检索和准备。在适合的任务上，复用已有成果有机会减少执行时间与 Token 消耗

见[github issue 40](https://github.com/clementineyyy/pi/issues/40)，目前准备所有记忆一定等用户确认之后再保存，宁愿不存记忆也不要存错误记忆；个人偏好、性格等用户相关记忆随任务载入，任务专属记忆按需读取。记忆按类别放入不同文件夹，每个文件夹用一个 index.md 介绍其中的记忆，Personal Agent 根据当前任务继续读取相关文件


## 提示词构建
一开始没有加上日期，导致问日期都是错的 (pi和claude code都加入了日期)。

解决方案：system prompt中加上日期，优化system prompt构建。见[github issue 19](https://github.com/clementineyyy/pi/issues/19)


## 会话持久化
采用pi-coding-agent设计+codex的SQLite数据库快速索引。见[github issue 9](https://github.com/clementineyyy/pi/issues/9)

## 长任务处理
在 Pi 里不是一个单一功能，而是多层机制叠加的结果；具体见[长任务处理可讲的点](https://www.cnblogs.com/informatics/articles/22755039#11-%E5%85%AD%E5%B1%82%E6%9C%BA%E5%88%B6%E6%80%BB%E8%A7%88)

## 安全模式
参考claude code博客实现的auto mode: classfier自动处理，避免打扰用户同时保证安全，具体见[github issue 41](https://github.com/clementineyyy/pi/issues/41) 提示词工程+harness检测路径来确保正确分类

## 有效指标
### 好用程度方面
~~不看日活，不看 token 消耗量，不看用户时长，因为 Personal Agent 并不是靠贩卖注意力来产生营收的~~，和用户信任程度相关；Personal Agent 经典用户画像是高频打开，但每次的使用时长极低，背后负责处理任务的机器 24 小时连轴转，因为被塞满了各种任务：
1. 看托管的事务数；Personal Agent 的钱，来自用户为“把事办成”付的费，或者是个人版按月订阅/企业那边已经开始按结果收钱。而对于交互和时长，那都是烧的雪花花的 token，尽可能少吧；又可以分为：
  * 用户交给它办了多少件事，比如托管率：多少用户在托管
  * 它办成了多少件，比如完成率：交出去的事，办成了几成
  * 按事算的留存 (和主动服务相关)：一件事托管 30 天后，还在不在 AI 手里
3. 看用户打开次数：Personal Agent 把事情办得越好，用户需要打开它的次数就越少；一个交代完事情、之后再没打开过的用户，在日活报表里叫沉默用户，可这位用户用得最好

### 成本方面
计算、显示并优化缓存命中率：涉及到上下文和系统提示词的设计，具体见[Prompt cache可讲的点](https://www.cnblogs.com/informatics/articles/22755067)

### 响应速度方面
未实现，[github issue 44](https://github.com/clementineyyy/pi/issues/44)

设计方案是[Henry 的响应速度优化策略](https://my.feishu.cn/wiki/PlCswDs2ciJm9jkJ4DScOWEtnWb)

## 架构特点-即插即用
[github issue 13](https://github.com/clementineyyy/pi/issues/13)


## 更多
agent core/loop所有内容、基于事件系统/消息队列/发布-订阅模式、进程间通讯、缓存、微服务架构、CI/CD测试


没改动的部分可以按照Pi的设计来回答/写