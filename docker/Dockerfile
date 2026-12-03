# HLS 中继 hls-relay（一个容器，nginx + ffmpeg + ondemand）
# 镜像里只有运行环境（nginx / ffmpeg / python3 / supervisor）和启动配置，
# 中继代码不 COPY 进镜像：compose 把 ./relay 挂载到 /root/hls-relay，
# 代码只有挂载这一份，改代码直接改 relay/ 下的文件，重启容器就行，不用重建镜像。
# 基础镜像要拉一次 nginx:alpine，再在上面装 ffmpeg / python3 / supervisor。
FROM nginx:alpine
RUN apk add --no-cache ffmpeg python3 supervisor iproute2 procps curl bash openssl ttf-dejavu \
 && rm -f /etc/nginx/conf.d/default.conf
COPY supervisord.conf /etc/supervisord.conf
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh \
 && mkdir -p /var/www/html/loading /var/log/nginx
EXPOSE 8080
ENTRYPOINT ["/entrypoint.sh"]
CMD ["supervisord", "-c", "/etc/supervisord.conf"]
