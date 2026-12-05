FROM node:22-alpine

ENV NODE_ENV=production \
    PORT=5000

WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY --chown=node:node . .
RUN mkdir -p /app/data && chown -R node:node /app/data

USER node
EXPOSE 5000
CMD ["node", "server.js"]
