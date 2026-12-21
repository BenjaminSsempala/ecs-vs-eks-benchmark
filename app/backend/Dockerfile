# Install production dependencies from the lockfile
FROM node:26-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# Runtime image: app code plus installed dependencies
FROM node:26-alpine
WORKDIR /app
ENV NODE_EXTRA_CA_CERTS=/app/rds-ca-bundle.pem
COPY --from=deps /app/node_modules ./node_modules
COPY package.json server.js seed.js rds-ca-bundle.pem ./
USER node
EXPOSE 3000
CMD ["node", "server.js"]
