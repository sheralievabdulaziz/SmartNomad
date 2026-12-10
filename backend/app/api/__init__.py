from app.api import auth, demo, health, public, routes, telegram, trips

ROUTERS = [health.router, auth.router, routes.router, trips.router, telegram.router, demo.router, public.router]
