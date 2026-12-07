---
layout: post
title: Personal Agent：面向个人的智能体
date: 2026-11-29 09:30:00
description: 本文是作者开发的Personal Agent项目文档。
tags: agent-harnessing ai-coding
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

personal agent特质见henry li飞书笔记：
持续在线always-on、主动帮助&长期跟进事务的能力 (不仅要把事办完、还要持续关注和推动进展)、长期记忆更懂你、agent core/loop所有内容、基于事件系统/消息队列/发布-订阅模式、进程间通讯、缓存、微服务架构、CI/CD测试

Personal Agent有效指标：~~不看日活，不看token 消耗量~~，看托管的事务数

桌面端只是连接器，真正的agent loop跑在云上，只有这样才可以随时随地交代工作，也可以连上多个设备，随时跟它联系。你不必先打开某一台电脑，才跟自己的agent说话。它会比一个做在本地的应用，扩展性更强；也正因为 agent 可以一直在线，它更容易接入到更多软件里：一个 always-on 的 agent，可以进到 Slack，进到飞书这样的 IM，也可以接管邮箱，接管 Notion。agent 脱离绑定的那一台电脑本身，才能成为真正的 always-on

没改动的部分可以按照Pi的设计来回答/写

## 提示词构建
一开始没有加上日期，导致问日期都是错的 (pi和claude code都加入了日期)。

解决方案：system prompt中加上日期，优化system prompt构建。见[github issue 19](https://github.com/clementineyyy/pi/issues/19)


## 云端personal agent控制本地电脑PC
需安装本机 Companion。见[github issue 2](https://github.com/clementineyyy/pi/issues/3)



## 记忆系统
记忆系统一定要做好了，不然personal agent不懂用户

## 会话持久化
采用pi-coding-agent设计+codex的SQLite数据库快速索引。见[github issue 9](https://github.com/clementineyyy/pi/issues/9)

## 长任务处理
在 Pi 里不是一个单一功能，而是多层机制叠加的结果；具体见[长任务处理可讲的点](https://www.cnblogs.com/informatics/articles/22755039#11-%E5%85%AD%E5%B1%82%E6%9C%BA%E5%88%B6%E6%80%BB%E8%A7%88)

## 计算、显示并优化缓存命中率
具体见[Prompt cache可讲的点](https://www.cnblogs.com/informatics/articles/22755067)