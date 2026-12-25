from pydantic import BaseModel, Field


class ProjectCreate(BaseModel):
    name: str
    color: str = "#7cff2e"


class ProjectOrder(BaseModel):
    previous: list[int]
    ordered: list[int]


class ProjectUpdate(BaseModel):
    name: str | None = None
    color: str | None = None


class TagCreate(BaseModel):
    name: str
    project_id: int


class TagUpdate(BaseModel):
    name: str | None = None
    color: str | None = None  # "" clears the color


class TimerStart(BaseModel):
    title: str
    project_id: int
    tags: list[str] = Field(default_factory=list)


class EntryCreate(BaseModel):
    title: str
    project_id: int
    start_time: str
    end_time: str
    tags: list[str] = Field(default_factory=list)


class EntryUpdate(BaseModel):
    title: str | None = None
    start_time: str | None = None
    end_time: str | None = None
    project_id: int | None = None
    tags: list[str] | None = None


class ApiLogin(BaseModel):
    username: str
    password: str


class ApiRefresh(BaseModel):
    refresh_token: str
