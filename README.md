# Quality Car Care

## Connect the app to Supabase

1. Create a Supabase project, or open the project you want to use.
2. In the Supabase dashboard, open **Project Settings → API**. Copy the
   **Project URL** and the **anon/public key**.
3. Copy `.env.example` to `.env.local` and replace the example values:

   ```sh
   cp .env.example .env.local
   ```

   Set `VITE_SUPABASE_URL` to the Project URL and `VITE_SUPABASE_ANON_KEY` to
   the anon/public key. Never put a `service_role` key in this frontend app or
   commit real credentials.
4. Apply every SQL file in `supabase/migrations/` using the Supabase SQL Editor,
   one at a time in filename order. The seed migration inserts the shop's
   default settings and service menu. The first user to sign up after applying
   the migrations is automatically provisioned as the active admin.
5. Install dependencies and start the app:

   ```sh
   npm install
   npm run dev
   ```

The Supabase client is initialized in `src/lib/supabase.ts`. Restart the Vite
server after changing environment variables.
