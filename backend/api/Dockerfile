FROM node:20-alpine

WORKDIR /app

COPY package.json ./
RUN npm install --production && npm cache clean --force

COPY server.js ./

# Non-root user for security
RUN addgroup -S ppapi && adduser -S ppapi -G ppapi
USER ppapi

EXPOSE 3000

CMD ["node", "server.js"]
