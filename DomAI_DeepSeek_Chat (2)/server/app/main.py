import os
from typing import List, Literal

import httpx
from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

load_dotenv()

API_KEY = os.getenv("DEEPSEEK_API_KEY", "").strip()
BASE_URL = os.getenv("DEEPSEEK_BASE_URL", "https://api.deepseek.com").rstrip("/")
MODEL = os.getenv("DEEPSEEK_MODEL", "deepseek-chat").strip()

app = FastAPI(title="ДомAI API", version="0.1.0")

# Для локальной разработки. Перед публичным запуском ограничьте origins.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["GET", "POST"],
    allow_headers=["*"],
)

class ChatMessage(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=8000)

class ChatRequest(BaseModel):
    messages: List[ChatMessage] = Field(min_length=1, max_length=20)

@app.get("/health")
async def health():
    return {"ok": True, "service": "domai-api"}

@app.post("/api/chat")
async def chat(body: ChatRequest):
    if not API_KEY:
        raise HTTPException(
            status_code=503,
            detail="На сервере ещё не настроен DEEPSEEK_API_KEY."
        )

    payload = {
        "model": MODEL,
        "messages": [m.model_dump() for m in body.messages],
        "stream": False,
    }
    headers = {
        "Authorization": f"Bearer {API_KEY}",
        "Content-Type": "application/json",
    }

    try:
        async with httpx.AsyncClient(timeout=60.0) as client:
            response = await client.post(
                f"{BASE_URL}/chat/completions",
                headers=headers,
                json=payload,
            )
        if response.status_code >= 400:
            # Не возвращаем клиенту секреты или полный ответ провайдера.
            raise HTTPException(
                status_code=502,
                detail=f"DeepSeek вернул ошибку (HTTP {response.status_code}). Проверьте ключ и настройки модели."
            )
        data = response.json()
        answer = data["choices"][0]["message"]["content"]
        if not isinstance(answer, str) or not answer.strip():
            raise ValueError("Empty response")
        return {"reply": answer}
    except HTTPException:
        raise
    except httpx.TimeoutException:
        raise HTTPException(status_code=504, detail="DeepSeek не ответил вовремя. Попробуйте ещё раз.")
    except (KeyError, IndexError, ValueError):
        raise HTTPException(status_code=502, detail="Не удалось прочитать ответ DeepSeek.")
    except httpx.HTTPError:
        raise HTTPException(status_code=502, detail="Не удалось связаться с DeepSeek.")
