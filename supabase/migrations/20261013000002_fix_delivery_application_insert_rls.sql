ALTER TABLE public.delivery_applications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Applicants view their own delivery applications"
  ON public.delivery_applications;
CREATE POLICY "Applicants view their own delivery applications"
  ON public.delivery_applications
  FOR SELECT
  TO authenticated
  USING (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Users create their own delivery applications"
  ON public.delivery_applications;
CREATE POLICY "Users create their own delivery applications"
  ON public.delivery_applications
  FOR INSERT
  TO authenticated
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND status = 'pending'
  );

DROP POLICY IF EXISTS "Staff manage delivery applications"
  ON public.delivery_applications;
CREATE POLICY "Staff manage delivery applications"
  ON public.delivery_applications
  FOR ALL
  TO authenticated
  USING (public.is_staff((SELECT auth.uid())))
  WITH CHECK (public.is_staff((SELECT auth.uid())));
