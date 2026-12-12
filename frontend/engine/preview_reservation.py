"""Protected preview-only reservation boundary for the existing fictional fixture."""
from .preview_arrival import handle as guarded_handle, ADMISSION
from .cloud_adapter import make_reservation_service
from .reservation_service import parse_reservation
from .arrival_service import ServiceError

def fixture_only(body):
    group, operation, space, size = parse_reservation(body)
    if group != 1 or size != 5:
        raise ServiceError("FIXTURE_ONLY", 403)

def handle(method,path,headers,read_body,env=None,factory=make_reservation_service,admission=ADMISSION):
    return guarded_handle(method,path,headers,read_body,env,factory,admission,
        paths=("/api/ilp-reservation","/v1/ilp/reservation"),parser=fixture_only)
