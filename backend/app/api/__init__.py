from app.api import (
    ai,
    assistant,
    auth,
    demo,
    health,
    public,
    rescue,
    routes,
    sms,
    telegram,
    tools_api,
    translate,
    trips,
)

ROUTERS = [
    health.router, auth.router, ai.router, assistant.router, translate.router, routes.router, trips.router, telegram.router,
    demo.router, public.router, rescue.pages, rescue.api, tools_api.router, sms.router,
]
