// Configuración de Supabase (Supabase > Project Settings > API).
// La clave "anon public" puede ir aquí: las tablas están protegidas y solo
// se accede a ellas mediante funciones que validan usuario, clave y rol.
// NUNCA escriba aquí la clave "service_role".
window.EV_CONFIG = {
  SUPABASE_URL: 'https://TU-PROYECTO.supabase.co',
  SUPABASE_ANON_KEY: 'TU-ANON-KEY',
  REFRESCO_SEG: 15   // cada cuántos segundos se actualiza una evaluación abierta
};
