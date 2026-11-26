FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive
ENV PATH="/usr/games:${PATH}"

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      fortune-mod fortunes-min cowsay netcat-openbsd && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY wisecow.sh .

# Strip Windows line endings and make the script executable
RUN sed -i 's/\r$//' wisecow.sh && chmod +x wisecow.sh

# Run as a non-root user; /app must be writable because the script creates a named pipe there
RUN useradd -r -u 10001 wisecow && chown wisecow /app
USER 10001

EXPOSE 4499
CMD ["./wisecow.sh"]