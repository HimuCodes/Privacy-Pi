FROM oven/bun:alpine

WORKDIR /app

COPY package.json ./
RUN bun install --production

COPY server.js ./

EXPOSE 3000

CMD ["bun", "run", "server.js"]
