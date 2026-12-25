"""Stateless FastAPI backend for the recommender.

Run from the repository root with `uvicorn backend.main:app --reload`.
The server loads the processed catalog and ranker at startup and keeps them
read-only in memory. It never stores request events or user profiles.
"""

from __future__ import annotations

import json
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated, Any, Literal

import joblib
import numpy as np
import pandas as pd
from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, model_validator

try:
    from ml import recommender as rec
except ImportError:  # running as a plain script from another working directory
    import sys

    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from ml import recommender as rec

try:
    from . import external_similar as external
except ImportError:  # running as a plain script from another working directory
    import external_similar as external

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
MODEL_VERSION = "v1.0"
MAX_EVENTS = 500
MAX_LIMIT = 100
MAX_ID_LENGTH = 128
MAX_QUERY_LENGTH = 200
MAX_GENRES = 20
MAX_GENRE_LENGTH = 40
MAX_SEED = 2**32 - 1
MAX_TITLE_LENGTH = 200
MAX_ARTIST_LENGTH = 200
MAX_PRIMARY_GENRE_LENGTH = 100
MAX_PREVIEW_URL_LENGTH = 2048

EVENT_COLUMNS = [
    "event_id",
    "user_id",
    "track_id",
    "started_at",
    "listened_ms",
    "duration_ms",
    "completion_ratio",
    "action",
    "source",
    "session_id",
]


class Event(BaseModel):
    """One listening event."""

    model_config = ConfigDict(extra="forbid")

    event_id: str = Field(min_length=1, max_length=MAX_ID_LENGTH)
    user_id: str = Field(min_length=1, max_length=MAX_ID_LENGTH)
    track_id: str = Field(min_length=1, max_length=MAX_ID_LENGTH)
    started_at: AwareDatetime
    listened_ms: int = Field(ge=0)
    duration_ms: int = Field(gt=0)
    completion_ratio: float = Field(ge=0.0, le=1.0)
    action: Literal["play", "skip", "like", "dislike", "replay"]
    source: Literal["recommendation", "search", "library"]
    session_id: str = Field(min_length=1, max_length=MAX_ID_LENGTH)

    @model_validator(mode="after")
    def check_listened_ms(self) -> "Event":
        """Reject events that listened longer than the track duration."""
        if self.listened_ms > self.duration_ms:
            raise ValueError("listened_ms cannot exceed duration_ms")
        return self


class RecommendRequest(BaseModel):
    """Request body for POST /recommend."""

    model_config = ConfigDict(extra="forbid")

    now: AwareDatetime
    limit: int = Field(default=20, ge=1, le=MAX_LIMIT)
    session_id: str = Field(min_length=1, max_length=MAX_ID_LENGTH)
    events: list[Event] = Field(default_factory=list, max_length=MAX_EVENTS)
    favorite_genres: list[
        Annotated[str, Field(min_length=1, max_length=MAX_GENRE_LENGTH)]
    ] = Field(default_factory=list, max_length=MAX_GENRES)
    seed: int | None = Field(default=None, ge=0, le=MAX_SEED)
    mode: Literal["context", "general"] = "context"


class TrackOut(BaseModel):
    """Public track metadata."""

    track_id: str
    track_name: str
    track_artist: str
    track_popularity: int
    track_album_id: str | None = None
    track_album_name: str | None = None
    track_album_release_date: str | None = None
    playlist_name: str | None = None
    playlist_id: str | None = None
    playlist_genre: str
    playlist_subgenre: str
    danceability: float
    energy: float
    valence: float
    speechiness: float
    acousticness: float
    instrumentalness: float
    liveness: float
    key: int | None = None
    mode: int | None = None
    loudness: float
    tempo: float
    duration_ms: int
    release_year: int | None = None
    genre_id: int | None = None
    subgenre_id: int | None = None


class SimilarTrack(TrackOut):
    """Similar track with its cosine similarity to the query track."""

    score: float


class Recommendation(BaseModel):
    """One recommended track."""

    track_id: str
    track_name: str
    track_artist: str
    playlist_genre: str
    score: float
    explore: bool


class RecommendResponse(BaseModel):
    """Response body for POST /recommend."""

    model_version: str
    recommendations: list[Recommendation]


class SimilarExternalRequest(BaseModel):
    """Request body for POST /similar/external."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=MAX_TITLE_LENGTH)
    artist: str = Field(min_length=1, max_length=MAX_ARTIST_LENGTH)
    primary_genre: str | None = Field(
        default=None, max_length=MAX_PRIMARY_GENRE_LENGTH
    )
    preview_url: str = Field(min_length=1, max_length=MAX_PREVIEW_URL_LENGTH)
    now: AwareDatetime
    limit: int = Field(default=20, ge=1, le=MAX_LIMIT)
    session_id: str = Field(min_length=1, max_length=MAX_ID_LENGTH)
    events: list[Event] = Field(default_factory=list, max_length=MAX_EVENTS)
    favorite_genres: list[
        Annotated[str, Field(min_length=1, max_length=MAX_GENRE_LENGTH)]
    ] = Field(default_factory=list, max_length=MAX_GENRES)
    seed: int | None = Field(default=None, ge=0, le=MAX_SEED)
    mode: Literal["context", "general"] = "context"


class SimilarExternalResponse(BaseModel):
    """Response body for POST /similar/external."""

    model_version: str
    mode: Literal["audio", "genre_only"]
    recommendations: list[Recommendation]


class HealthResponse(BaseModel):
    """Response body for GET /health."""

    status: str
    model_version: str


class NeutralScaler:
    """Identity fallback scaler for injected test catalogs without a scaler."""

    def __init__(self) -> None:
        self.mean_ = np.zeros(5, dtype=np.float64)
        self.scale_ = np.ones(5, dtype=np.float64)


class CatalogState:
    """Read-only in-memory catalog, vectors, index and ranker."""

    def __init__(
        self,
        tracks: pd.DataFrame,
        vectors: np.ndarray,
        track_index: dict[str, int],
        artifact: dict,
        scaler: Any | None = None,
    ) -> None:
        self.tracks = tracks.reset_index(drop=True)
        self.vectors = np.asarray(vectors, dtype=np.float32)
        self.track_index = {str(key): int(value) for key, value in track_index.items()}
        self.artifact = artifact
        self.scaler = scaler if scaler is not None else NeutralScaler()
        self.audio_matrix = rec.external_audio_matrix(self.vectors)
        self.name_lower = self.tracks["track_name"].astype(str).str.lower()
        self.artist_lower = self.tracks["track_artist"].astype(str).str.lower()
        self.records = [
            {column: native_value(value) for column, value in row.items()}
            for row in self.tracks.to_dict(orient="records")
        ]


def native_value(value: object) -> object:
    """Convert numpy and pandas scalar values into plain Python values."""
    if isinstance(value, np.integer):
        return int(value)
    if isinstance(value, np.floating):
        return None if pd.isna(value) else float(value)
    if isinstance(value, np.bool_):
        return bool(value)
    if pd.isna(value):
        return None
    return value


def load_state(data_dir: Path = DATA_DIR) -> CatalogState:
    """Load the processed catalog, vectors, index and ranker from disk."""
    tracks_file = data_dir / "tracks.parquet"
    vectors_file = data_dir / "track_vectors.npy"
    index_file = data_dir / "track_index.json"
    ranker_file = data_dir / "ranker.joblib"
    scaler_file = data_dir / "scaler.joblib"
    for path in (
        tracks_file,
        vectors_file,
        index_file,
        ranker_file,
        scaler_file,
    ):
        if not path.exists():
            raise FileNotFoundError(
                f"Missing {path.name}. Run ml/preprocess.py, ml/simulator.py "
                "and ml/recommender.py first."
            )
    tracks = pd.read_parquet(tracks_file)
    vectors = np.load(vectors_file)
    track_index = json.loads(index_file.read_text(encoding="utf-8"))
    artifact = rec.load_ranker(ranker_file)
    scaler = joblib.load(scaler_file)
    return CatalogState(tracks, vectors, track_index, artifact, scaler=scaler)


def events_frame(events: list[Event]) -> pd.DataFrame:
    """Convert validated request events into the dataframe used by the ML code."""
    if not events:
        return pd.DataFrame(columns=EVENT_COLUMNS)
    return pd.DataFrame(
        [
            {
                "event_id": event.event_id,
                "user_id": event.user_id,
                "track_id": event.track_id,
                "started_at": event.started_at,
                "listened_ms": event.listened_ms,
                "duration_ms": event.duration_ms,
                "completion_ratio": event.completion_ratio,
                "action": event.action,
                "source": event.source,
                "session_id": event.session_id,
            }
            for event in events
        ],
        columns=EVENT_COLUMNS,
    )


def create_app(
    state: CatalogState | None = None,
    *,
    preview_fetcher: Any | None = None,
    audio_analyzer: Any | None = None,
) -> FastAPI:
    """Create the FastAPI app, optionally with injected catalog and services."""

    @asynccontextmanager
    async def lifespan(application: FastAPI):
        if state is not None:
            application.state.catalog = state
        else:
            application.state.catalog = load_state()
        fetcher = preview_fetcher or external.PreviewFetcher()
        analyzer = audio_analyzer or external.ReccoBeatsAnalyzer()
        application.state.preview_fetcher = fetcher
        application.state.audio_analyzer = analyzer
        try:
            yield
        finally:
            for service in (fetcher, analyzer):
                close = getattr(service, "close", None)
                if callable(close):
                    close()

    application = FastAPI(
        title="Context-Aware Music Recommender",
        version=MODEL_VERSION,
        lifespan=lifespan,
    )
    application.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @application.get("/health", response_model=HealthResponse)
    def health(request: Request) -> HealthResponse:
        """Report service and model version."""
        request.app.state.catalog  # ensure startup state is present
        return HealthResponse(status="ok", model_version=MODEL_VERSION)

    @application.get("/tracks/search", response_model=list[TrackOut])
    def search_tracks(
        request: Request,
        q: str = Query(default="", max_length=MAX_QUERY_LENGTH),
        genre: str | None = Query(default=None, max_length=MAX_GENRE_LENGTH),
        limit: int = Query(default=20, ge=1, le=MAX_LIMIT),
        offset: int = Query(default=0, ge=0),
    ) -> list[dict]:
        """Case-insensitive substring search on track name or artist."""
        catalog: CatalogState = request.app.state.catalog
        needle = q.lower()
        mask = catalog.name_lower.str.contains(
            needle, regex=False, na=False
        ) | catalog.artist_lower.str.contains(needle, regex=False, na=False)
        if genre:
            mask &= catalog.tracks["playlist_genre"].str.casefold() == genre.casefold()
        matches = catalog.tracks.loc[mask].sort_values(
            ["track_popularity", "track_id"],
            ascending=[False, True],
            kind="mergesort",
        )
        return [
            catalog.records[int(row)]
            for row in matches.index[offset : offset + limit]
        ]

    @application.get("/tracks/{track_id}", response_model=TrackOut)
    def get_track(track_id: str, request: Request) -> dict:
        """Return metadata for one track."""
        catalog: CatalogState = request.app.state.catalog
        row = catalog.track_index.get(track_id)
        if row is None:
            raise HTTPException(status_code=404, detail="Track not found")
        return catalog.records[row]

    @application.get(
        "/tracks/{track_id}/similar", response_model=list[SimilarTrack]
    )
    def similar_tracks(
        track_id: str,
        request: Request,
        limit: int = Query(default=10, ge=1, le=MAX_LIMIT),
    ) -> list[dict]:
        """Nearest tracks by cosine similarity."""
        catalog: CatalogState = request.app.state.catalog
        row = catalog.track_index.get(track_id)
        if row is None:
            raise HTTPException(status_code=404, detail="Track not found")
        scores = np.asarray(
            catalog.vectors.astype(np.float64) @ catalog.vectors[row].astype(np.float64),
            dtype=np.float64,
        )
        scores[row] = -np.inf
        order = np.argsort(-scores, kind="mergesort")
        results: list[dict] = []
        for position in order:
            if len(results) == limit:
                break
            if not np.isfinite(scores[position]):
                continue
            record = dict(catalog.records[int(position)])
            record["score"] = float(scores[position])
            results.append(record)
        return results

    @application.post("/recommend", response_model=RecommendResponse)
    def recommend_endpoint(
        payload: RecommendRequest, request: Request
    ) -> RecommendResponse:
        """Compute recommendations from the request events and discard them."""
        catalog: CatalogState = request.app.state.catalog
        history = events_frame(payload.events)
        now = pd.Timestamp(payload.now)
        items = rec.recommend(
            history,
            catalog.tracks,
            catalog.vectors,
            catalog.track_index,
            catalog.artifact,
            now,
            limit=payload.limit,
            session_id=payload.session_id,
            favorite_genres=payload.favorite_genres or None,
            seed=payload.seed,
            mode=payload.mode,
        )
        recommendations = []
        for item in items:
            record = catalog.records[catalog.track_index[item["track_id"]]]
            recommendations.append(
                Recommendation(
                    track_id=item["track_id"],
                    track_name=record["track_name"],
                    track_artist=record["track_artist"],
                    playlist_genre=record["playlist_genre"],
                    score=item["score"],
                    explore=item["explore"],
                )
            )
        return RecommendResponse(
            model_version=MODEL_VERSION, recommendations=recommendations
        )

    @application.post(
        "/similar/external", response_model=SimilarExternalResponse
    )
    def similar_external_endpoint(
        payload: SimilarExternalRequest, request: Request
    ) -> SimilarExternalResponse:
        """Find catalog tracks similar to one transient external preview."""
        catalog: CatalogState = request.app.state.catalog
        try:
            external.validate_preview_url(payload.preview_url)
        except external.PreviewUrlError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

        mapped_genre = rec.map_external_genre(payload.primary_genre)
        fetcher = request.app.state.preview_fetcher
        analyzer = request.app.state.audio_analyzer
        mode: Literal["audio", "genre_only"] = "audio"
        candidate_rows: list[int] | None = None
        try:
            downloaded = fetcher.fetch(payload.preview_url)
            features = analyzer.analyze(
                downloaded.data, downloaded.content_type
            )
            query_vector = rec.external_audio_vector(
                features, catalog.scaler
            )
            if not np.any(query_vector):
                raise external.AnalysisError("Audio vector is empty")
            scores = rec.external_similarity_scores(
                catalog.audio_matrix,
                query_vector,
                catalog.tracks,
                mapped_genre,
            )
            candidate_rows = rec.select_top_similarity_rows(
                scores, rec.SIMILAR_CANDIDATE_COUNT
            )
        except external.PreviewUrlError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc
        except Exception:
            candidate_rows = None

        if candidate_rows is None:
            if mapped_genre is None:
                raise HTTPException(
                    status_code=422,
                    detail=(
                        "Could not analyze the external preview and no "
                        "catalog genre mapping is available"
                    ),
                )
            candidate_rows = rec.genre_candidate_rows(
                catalog.tracks,
                mapped_genre,
                rec.SIMILAR_CANDIDATE_COUNT,
            )
            mode = "genre_only"

        if not candidate_rows:
            raise HTTPException(
                status_code=422,
                detail="No catalog tracks are available for this request",
            )

        items = rec.rank_external_candidates(
            events_frame(payload.events),
            catalog.tracks,
            catalog.vectors,
            catalog.track_index,
            catalog.artifact,
            pd.Timestamp(payload.now),
            candidate_rows,
            session_id=payload.session_id,
            limit=payload.limit,
            seed=payload.seed,
            mode=payload.mode,
        )
        recommendations = []
        for item in items:
            record = catalog.records[catalog.track_index[item["track_id"]]]
            recommendations.append(
                Recommendation(
                    track_id=item["track_id"],
                    track_name=record["track_name"],
                    track_artist=record["track_artist"],
                    playlist_genre=record["playlist_genre"],
                    score=item["score"],
                    explore=item["explore"],
                )
            )
        return SimilarExternalResponse(
            model_version=MODEL_VERSION,
            mode=mode,
            recommendations=recommendations,
        )

    return application


app = create_app()
