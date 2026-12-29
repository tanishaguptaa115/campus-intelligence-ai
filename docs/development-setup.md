# Local Development Setup

## Requirements
- Node.js 20+ and npm
- Python 3.11+
- Git
- A Supabase project

## Clone
```bash
git clone https://github.com/tanishaguptaa115/campus-intelligence-ai.git
cd campus-intelligence-ai
```

## Frontend
```bash
cd frontend
npm install
```
Create `frontend/.env.local` using `frontend/.env.example`, then run `npm run dev` and open http://localhost:5173.

## Backend
In a second terminal:
```bash
cd backend
python -m venv .venv
```
Activate on Windows PowerShell: `.venv\\Scripts\\Activate.ps1`. On macOS/Linux: `source .venv/bin/activate`.

Then:
```bash
pip install -r requirements.txt
copy .env.example .env
uvicorn app.main:app --reload --port 8000
```
On macOS/Linux use `cp .env.example .env` instead of `copy`. API docs: http://localhost:8000/docs. Health: http://localhost:8000/api/v1/health.

## Supabase safety
Use only the public anon/publishable key in frontend configuration. Keep the service-role key server-side and out of Git. Enable Row Level Security before exposing tables. Use synthetic demo data until access policies are tested.
