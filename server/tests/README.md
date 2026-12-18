# 后端公开 API 测试

## 运行

在 `server` 目录执行：

```powershell
python -m pytest -q
```

需要项目运行依赖 FastAPI、SQLAlchemy 和 pytest。当前机器默认 `python`
如环境缺依赖，先执行 `python -m pip install -r requirements.txt pytest httpx`；本机审查时已补齐 SQLAlchemy/PyMySQL，可直接执行：

```powershell
D:\mamba\python.exe -m pytest -q
```

安装这些依赖后无需启动 uvicorn、MySQL、OBS 或模型服务。

## 隔离与覆盖

- 每个用例重新加载应用配置，使用 `tmp_path` 下的独立 SQLite 数据库和音频目录。
- 通过环境变量和 monkeypatch 隔离鉴权、存储及故障配置；JWT 由测试自行签名。
- 生产配置的上游 DNS 被替换为固定公网地址，不会发出真实 DNS 或上游请求。
- 重定向测试仅启动两个 `127.0.0.1` 临时 HTTP 服务，验证初始凭证和跨源不转发；
  不访问本机已有服务，测试结束会关闭临时服务。
- 测试断言公开 HTTP API 行为，覆盖认证、用户隔离、路径穿越、音频生命周期、
  大小限制、并发 upsert、health degraded 和重定向凭证保护。
- 故障注入覆盖替换/删除时的数据库失败、对象删除失败重试、请求断连和非法 Content-Length。
  TestClient 默认向上抛服务端异常，因此数据库故障用例用 `pytest.raises` 验证异常已触发，再恢复正常数据库检查旧对象仍可读。

- test_sync.py 覆盖时间边界、不同用户同步删除、长 ID、替换清理和删除时并发上传。

本次回归通过 51 项测试。测试使用 SQLite 与本地文件，生产数据库及云对象存储仍须单独验收。
