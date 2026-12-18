FROM node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f
WORKDIR /app
ENV NODE_ENV=production
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-fund --no-audit
COPY src ./src
# Numeric ID of the "node" user, so Kubernetes can verify it is not root.
USER 1000
EXPOSE 8080
CMD ["node", "src/main.js"]
