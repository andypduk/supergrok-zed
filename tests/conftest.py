import pytest

from supergrok_zed.config import Settings


@pytest.fixture
def settings() -> Settings:
    return Settings(api_key="test-key")
