import { useEffect, useState } from 'react';
import { BookingPage } from '@/pages/BookingPage';
import { ManageBookingPage } from '@/pages/ManageBookingPage';
import { StaffApp } from '@/pages/staff/StaffApp';

function App() {
  const [hash, setHash] = useState(window.location.hash);

  useEffect(() => {
    const onChange = () => setHash(window.location.hash);
    window.addEventListener('hashchange', onChange);
    return () => window.removeEventListener('hashchange', onChange);
  }, []);

  const isStaff = hash.startsWith('#staff');

  if (isStaff) return <StaffApp />;
  if (hash.startsWith('#manage')) return <ManageBookingPage />;
  return <BookingPage />;
}

export default App;
