# HLS 中继 hls-relay（一个容器，nginx + ffmpeg + ondemand）
# 频道不在镜像里写死，用户在 streams.conf 里自己定义。
# 基础镜像要拉一次 nginx:alpine，再在上面装 ffmpeg / python3 / supervisor。
FROM nginx:alpine
RUN apk add --no-cache ffmpeg python3 supervisor iproute2 procps curl bash openssl \
 && rm -f /etc/nginx/conf.d/default.conf
COPY supervisord.conf /etc/supervisord.conf
COPY entrypoint.sh /entrypoint.sh
COPY relay/ /root/hls-relay/
RUN chmod +x /root/hls-relay/*.sh /entrypoint.sh \
 && mkdir -p /var/www/html/loading /var/log/nginx
EXPOSE 8080
ENTRYPOINT ["/entrypoint.sh"]
CMD ["supervisord", "-c", "/etc/supervisord.conf"]
