"""
Pydantic Schemas for Multi-Device Authentication and User Management.
"""

from typing import Optional, List
from datetime import datetime
from pydantic import BaseModel, EmailStr, Field, ConfigDict, field_validator


class UserCreate(BaseModel):
    email: EmailStr
    password: str = Field(..., min_length=6, max_length=72)
    full_name: Optional[str] = Field(default=None, max_length=255)
    consent_accepted: bool = Field(..., description="User biometric consent confirmation")
    device_id: Optional[str] = Field(default=None, max_length=128)
    device_name: Optional[str] = Field(default=None, max_length=255)
    platform: Optional[str] = Field(default="android", max_length=64)

    @field_validator("password")
    @classmethod
    def validate_password_not_blank(cls, v: str) -> str:
        if not v or not v.strip() or len(v.strip()) < 6:
            raise ValueError("Password must be at least 6 non-whitespace characters.")
        return v

    @field_validator("full_name")
    @classmethod
    def clean_full_name(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        stripped = v.strip()
        return stripped if stripped else None


class UserLogin(BaseModel):
    email: EmailStr
    password: str
    device_id: Optional[str] = Field(default=None, max_length=128)
    device_name: Optional[str] = Field(default=None, max_length=255)
    platform: Optional[str] = Field(default="android", max_length=64)


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(..., min_length=16)
    device_id: Optional[str] = Field(default=None, max_length=128)


class LogoutRequest(BaseModel):
    refresh_token: Optional[str] = None
    device_id: Optional[str] = None


class UserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    email: str
    full_name: Optional[str] = None
    pseudonym_id: str
    role: str = "researcher"
    consent_accepted: bool
    is_active: bool
    created_at: datetime


class TokenResponse(BaseModel):
    access_token: str
    refresh_token: Optional[str] = None
    expires_in: int = 3600
    token_type: str = "bearer"
    device_id: Optional[str] = None
    user: UserResponse


class DeviceSessionInfo(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    device_id: str
    device_name: Optional[str] = None
    platform: Optional[str] = None
    created_at: datetime
    last_used_at: Optional[datetime] = None
    expires_at: datetime
    is_revoked: bool


class ConsentUpdate(BaseModel):
    consent_accepted: bool
