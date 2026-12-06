#!/bin/sh
# 供 SSH_ASKPASS 使用：输出 SSH_PASSWORD 环境变量。
# Used by SSH_ASKPASS: print the SSH_PASSWORD environment variable.
printf '%s\n' "$SSH_PASSWORD"
