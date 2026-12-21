FROM node:22-alpine as builder
WORKDIR /app
COPY package*.json ./

FROM builder as deps
RUN npm ci --omit=dev


FROM node:22-alpine as runner
WORKDIR /app
ENV NODE_EXTRA_CA_CERTS=/app/rds-ca-bundle.pem
COPY server.js seed.js rds-ca-bundle.pem ./
COPY --from=builder /app ./
COPY --from=deps /app/node_modules ./node_modules
USER node
EXPOSE 3000
CMD ["node", "server.js"]
