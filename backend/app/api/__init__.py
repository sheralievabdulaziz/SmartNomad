from app.api import auth, demo, health, public, rescue, routes, telegram, trips

ROUTERS = [
    health.router, auth.router, routes.router, trips.router, telegram.router, demo.router, public.router,
    rescue.pages, rescue.api,
]
