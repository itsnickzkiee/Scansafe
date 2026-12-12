"""Production reservation-only endpoint, gated by the same activation flag."""
from .production_arrival import handle as guarded_handle, ADMISSION
from .reservation_service import parse_reservation
from .cloud_adapter import make_reservation_service

def handle(method,path,headers,read_body,env=None,factory=make_reservation_service,admission=ADMISSION):
    return guarded_handle(method,path,headers,read_body,env,factory,admission,
        paths=("/api/ilp-reservation","/v1/ilp/reservation"),parser=parse_reservation)