# 层理 · STRATUM

层理是一款面向 AI 应用开发（Agent 方向）的 HarmonyOS 模拟面试应用。你可以用语音或文字作答，面试后在能力树上找到薄弱考点，再逐题练习。**默认在本机判定，无需后端或 API Key。**

## 试一场面试

1. 在首页点「开始摸底」。[题库](entry/src/main/ets/model/TreeData.ets)覆盖 7 个模块、14 个考点，共 42 道题。每场从每个考点抽 1 题，优先选没问过的题。
2. 面试结束后，在复盘页对照自己的回答和参考答案，选一道题继续练习。也可以提前结束，只保存已提交的回答。
3. 回到首页，下滑查看能力树，上滑查看历史。果实表示考点最近一次的作答表现，黄叶表示待练，绿叶表示已练清。

## 运行客户端

用 DevEco Studio 打开项目根目录，安装 HarmonyOS SDK `26.0.0`，等待依赖同步完成。选择模拟器或真机，按 IDE 提示配置签名后运行 `entry`。

如需 AI 判定和换题，在「设置 → 高级设置与连接测试」中填写接口地址、模型名和 API Key，点「保存并测试」，再开启「用大模型判定和出题」。启用后，题目和回答会发送给模型服务。判定失败时回退到本地规则，练习中点「我不知道」换题则需要模型连接。

## 可选后端

[FastAPI 服务](server/)提供面试记录同步、录音存储和模型转发。用 Python 3.12 在项目根目录执行以下 PowerShell 命令，首次运行时从[配置示例](server/.env.example)创建 `.env`。

```powershell
cd server
if (!(Test-Path .env)) { Copy-Item .env.example .env }
python -m pip install -r requirements.txt
python -m uvicorn app:app --host 127.0.0.1 --port 8080
```

访问 [健康检查](http://127.0.0.1:8080/health) 验证服务。示例配置仅供本地开发，生产环境需启用 HTTPS、设置 `ENV=production` 和至少 32 字节的 `JWT_SECRET`，并为用户签发 JWT。

客户端需在 [Cloud.ets](entry/src/main/ets/logic/Cloud.ets) 中配置 `Cloud.BASE` 或预设 `cloud_url`，进入历史页时才会同步记录。录音上传还需单独开启「允许录音同步到云端」。

## 测试

- 客户端逻辑测试使用 DevEco Studio 自带的 Node.js，在项目根目录运行 `node tests/client.cjs`。
- 后端测试在 `server` 目录安装上述依赖后，运行 `python -m pip install pytest httpx` 和 `python -m pytest -q`。

## 许可证

[MIT](LICENSE)
