#!/bin/bash
# 部署脚本示例
set -e

function build_image() {
    echo "building image: $1"
}

function push_image() {
    echo "push image: $1"
}

function deploy_service() {
    local name=$1
    echo "deploy $name"
}

case "$1" in
    build)  build_image api ;;
    push)   push_image api ;;
    deploy) deploy_service api ;;
    *)      echo "usage: $0 {build|push|deploy}" ;;
esac
