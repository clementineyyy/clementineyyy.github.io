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

域名：personalagent.dpdns.org   来自https://dashboard.digitalplat.org/domains (2027/11/29到期，需提前续费)

目前本地代码和阿里云服务器上的网站不会自动同步。在本机改了代码，域名网站仍运行云服务器上的版本；需要把更新部署到 ECS 才会生效。

这次部署没有配置自动发布流程，所以更新需要手动触发。目前部署方式是把代码同步到服务器并重建、重启相关容器。之后可以配置 GitHub Actions：你把代码推送到指定分支后，由工作流自动部署到 ECS。即使配置了自动部署，本地尚未提交并推送的修改也不会自动上线。

# 技术栈

|  |  | 功能 |
| :---: | :---: | :---: |
| 数据库 | MySQL 8.4|   |