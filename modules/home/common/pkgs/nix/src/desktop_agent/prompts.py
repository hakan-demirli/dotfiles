"""The questions that wait for an answer of the user."""

import asyncio
import enum
import itertools
from collections.abc import Callable
from dataclasses import dataclass


class Source(enum.Enum):
    NETWORK = "network"
    BLUETOOTH = "bluetooth"
    DISK = "disk"


class Kind(enum.Enum):
    # Asks for the values of the fields.
    INPUT = "input"
    # Asks for yes or no.
    CONFIRM = "confirm"
    # Shows a code to type on the other device.
    DISPLAY = "display"


@dataclass(frozen=True)
class Field:
    name: str
    label: str
    secret: bool = True
    value: str = ""


@dataclass(frozen=True)
class Prompt:
    source: Source
    kind: Kind
    title: str
    message: str
    accept: str = "OK"
    code: str = ""
    fields: tuple[Field, ...] = ()

    def encode(self, prompt_id: int) -> dict[str, object]:
        return {
            "id": prompt_id,
            "source": self.source.value,
            "kind": self.kind.value,
            "title": self.title,
            "message": self.message,
            "accept": self.accept,
            "code": self.code,
            "fields": [
                {
                    "name": entry.name,
                    "label": entry.label,
                    "secret": entry.secret,
                    "value": entry.value,
                }
                for entry in self.fields
            ],
        }


class PromptCancelledError(Exception):
    pass


@dataclass
class Pending:
    prompt: Prompt
    answer: asyncio.Future[dict[str, str]]


class Prompts:
    """The questions that wait for the user, oldest first."""

    def __init__(self, publish: Callable[[], None]) -> None:
        self._publish = publish
        self._pending: dict[int, Pending] = {}
        self._ids = itertools.count(1)

    def encode(self) -> list[dict[str, object]]:
        return [entry.prompt.encode(key) for key, entry in self._pending.items()]

    async def ask(
        self, prompt: Prompt, timeout: float, key: Callable[[int], None] | None = None
    ) -> dict[str, str]:
        prompt_id = next(self._ids)
        answer: asyncio.Future[dict[str, str]] = (
            asyncio.get_running_loop().create_future()
        )
        self._pending[prompt_id] = Pending(prompt, answer)
        if key is not None:
            key(prompt_id)
        self._publish()
        try:
            return await asyncio.wait_for(answer, timeout)
        except (TimeoutError, asyncio.CancelledError) as error:
            if isinstance(error, asyncio.CancelledError) and not answer.cancelled():
                raise
            raise PromptCancelledError from error
        finally:
            self._pending.pop(prompt_id, None)
            self._publish()

    def answer(self, prompt_id: int, values: dict[str, str]) -> None:
        entry = self._pending.get(prompt_id)
        if entry is not None and not entry.answer.done():
            entry.answer.set_result(values)

    def cancel(self, prompt_id: int) -> None:
        entry = self._pending.get(prompt_id)
        if entry is not None and not entry.answer.done():
            entry.answer.cancel()

    def cancel_all(self) -> None:
        for prompt_id in tuple(self._pending):
            self.cancel(prompt_id)
