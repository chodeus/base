ARG BASE
FROM ${BASE}
ARG ACCOUNT
# IMAGE_STATS: base64 of {"app":"probe","image":"example/probe","revision":"abc1234","version":"1.2.3"}
ENV ACCOUNT=${ACCOUNT} \
    IMAGE_STATS="eyJhcHAiOiJwcm9iZSIsImltYWdlIjoiZXhhbXBsZS9wcm9iZSIsInJldmlzaW9uIjoiYWJjMTIzNCIsInZlcnNpb24iOiIxLjIuMyJ9"
COPY root/ /
