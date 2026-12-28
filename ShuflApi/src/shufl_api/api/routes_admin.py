"""Protected admin endpoints for triggering & monitoring delta-aware pipeline runs."""

from __future__ import annotations

from dataclasses import asdict
from typing import Annotated, Any

from fastapi import APIRouter, BackgroundTasks, Header, HTTPException, Request
from pydantic import BaseModel, Field

from shufl_api.pipeline.orchestrator import ALL_STAGES

router = APIRouter(prefix="/admin/pipeline", tags=["admin"])


class SyncTriggerRequest(BaseModel):
    only_new: bool = True
    with_images: bool = False
    force_embed: bool = False
    distill_concurrency: int = Field(default=8, ge=1, le=24)
    stages: list[str] = Field(default_factory=lambda: list(ALL_STAGES))


def _verify_admin_key(request: Request, x_admin_key: str | None) -> None:
    expected = request.app.state.settings.admin_api_key
    if not expected or x_admin_key != expected:
        raise HTTPException(status_code=401, detail="Invalid or missing X-Admin-Key")


@router.post("/sync")
async def trigger_pipeline_sync(
    body: SyncTriggerRequest,
    background_tasks: BackgroundTasks,
    request: Request,
    x_admin_key: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    _verify_admin_key(request, x_admin_key)

    invalid = [s for s in body.stages if s not in ALL_STAGES]
    if invalid:
        raise HTTPException(
            status_code=400,
            detail=f"Unknown stages: {invalid}. Allowed: {list(ALL_STAGES)}",
        )

    orchestrator = request.app.state.orchestrator
    run_state = orchestrator.create_run(body.stages)
    background_tasks.add_task(
        orchestrator.execute_run,
        run_state,
        only_new=body.only_new,
        with_images=body.with_images,
        distill_concurrency=body.distill_concurrency,
        force_embed=body.force_embed,
    )
    return asdict(run_state)


@router.get("/runs/{run_id}")
def get_pipeline_run(
    run_id: str,
    request: Request,
    x_admin_key: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    _verify_admin_key(request, x_admin_key)
    state = request.app.state.orchestrator.get_run(run_id)
    if state is None:
        raise HTTPException(status_code=404, detail=f"Pipeline run {run_id} not found")
    return asdict(state)
